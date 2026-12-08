import SwiftUI

/// 「指でなぞって言う」 (`ToneTrace`, 2026-12-08): six of the learner's newest words. Each is first watched — the model
/// plays while its tones draw themselves across the word — then traced: the learner draws the tones in one stroke while
/// saying the word (touching the pad starts the microphone; it stops when the voice ends). After the try the pad shows
/// the model's line, the stroke and the voice, syllable by syllable, with whether each was drawn and said right.
///
/// On the daily practice page (`ToneTraceCard`).
struct ToneTraceView: View {
    /// For the app's previews, without sound or microphone: the words, the stage and a stroke when given.
    var preview: Fixed? = nil

    struct Fixed {
        var words: [WordTones]
        var stage: Stage
        var stroke: [CGPoint] = []
        var outcome: ToneTrace.Outcome? = nil
        var voice: [[Double]] = []
    }

    enum Stage { case watch, trace, result }

    @Environment(\.dismiss) private var dismiss
    @Environment(DexStore.self) private var dex: DexStore?
    @State private var words: [WordTones] = []
    @State private var index = 0
    @State private var stage: Stage = .watch
    @State private var stroke: [CGPoint] = []
    @State private var padSize: CGSize = .zero
    @State private var modelDrawn: CGFloat = 1
    @State private var outcome: ToneTrace.Outcome?
    /// The try's voice per syllable (1–5 levels), drawn over the stroke after the try.
    @State private var voice: [[Double]] = []
    @State private var drawnRight = 0
    @State private var saidRight = 0
    @State private var finished = false
    @State private var empty = false
    @State private var player = LabPlayer()
    @State private var audio: [String: Data] = [:]
    @State private var recorder = VoiceRecorder()
    @State private var range: SpeakerRange? = LearnerVoiceRange.current
    @State private var judging = false
    @State private var micProblem: String?
    /// The finger is on the pad; a try that ends before the stroke does waits here for the finger to lift.
    @State private var fingerDown = false
    @State private var pending: [Float]?
    @State private var micDenied = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if finished {
                        summary
                    } else if empty {
                        Text(L("なぞる単語がまだありません。2〜3字の単語を図鑑か単語帳に入れると、ここで練習できます。"))
                            .scaledFont(size: 14)
                            .foregroundStyle(Theme.muted)
                            .fixedSize(horizontal: false, vertical: true)
                            .coachCard()
                    } else if words.indices.contains(index) {
                        wordView(words[index])
                    } else {
                        ProgressView().frame(maxWidth: .infinity, minHeight: 120)
                    }
                }
                .padding(16)
            }
            .scrollDisabled(stage == .trace)
            .background(Theme.background.ignoresSafeArea())
            .navigationTitle(L("指でなぞって言う"))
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
            guard words.isEmpty else { return }
            if let preview {
                words = preview.words
                stage = preview.stage
                stroke = preview.stroke
                outcome = preview.outcome
                voice = preview.voice
            } else {
                begin()
            }
        }
    }

    // MARK: - One word

    private func wordView(_ word: WordTones) -> some View {
        let tones = ToneTrace.said(word)
        return VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text(verbatim: "\(index + 1) / \(words.count)")
                    .scaledFont(size: 14, weight: .bold, monospacedDigit: true)
                    .foregroundStyle(Theme.muted)
                Spacer()
                Text(stageName)
                    .scaledFont(size: 13, weight: .bold)
                    .foregroundStyle(Theme.primaryInk)
            }
            ProgressView(value: Double(index), total: Double(max(1, words.count)))
                .tint(Theme.primary)
            VStack(spacing: 0) {
                HStack(spacing: 0) {
                    ForEach(Array(word.syllables.enumerated()), id: \.offset) { k, s in
                        VStack(spacing: 2) {
                            Text(verbatim: s.pinyin.isEmpty ? " " : s.pinyin)
                                .scaledFont(size: 15, weight: .semibold)
                                .foregroundStyle(Theme.primaryInk)
                            Text(verbatim: s.char)
                                .scaledFont(size: 40, weight: .heavy)
                                .foregroundStyle(Theme.foreground)
                            Text(ToneLabel.name(tones[safe: k] ?? s.tone))
                                .scaledFont(size: 11, weight: .bold)
                                .foregroundStyle(Theme.muted)
                        }
                        .frame(maxWidth: .infinity)
                    }
                }
                .accessibilityElement(children: .combine)
                pad(word, tones: tones)
                    .padding(.top, 8)
            }
            if stage == .result, let outcome {
                resultRows(word, tones: tones, outcome)
            }
            controls(word)
        }
        .task(id: word.headword) { await loadAudio(word) }
    }

    private var stageName: String {
        switch stage {
        case .watch: L("1. 見る")
        case .trace: L("2. なぞりながら言う")
        case .result: L("3. 確かめる")
        }
    }

    /// The pad: five levels, a column per syllable; the model's line (watching, and after the try), the stroke, and
    /// after the try the voice.
    private func pad(_ word: WordTones, tones: [Int]) -> some View {
        let n = tones.count
        return GeometryReader { geo in
            let size = geo.size
            ZStack {
                RoundedRectangle(cornerRadius: 18, style: .continuous).fill(Theme.card)
                // the five levels
                Path { p in
                    for level in 1...5 {
                        let y = Self.y(Double(level), size.height)
                        p.move(to: CGPoint(x: 8, y: y))
                        p.addLine(to: CGPoint(x: size.width - 8, y: y))
                    }
                }
                .stroke(Theme.border, style: StrokeStyle(lineWidth: 1, dash: [3, 5]))
                // the columns
                Path { p in
                    for k in 1..<max(1, n) {
                        let x = size.width * CGFloat(k) / CGFloat(n)
                        p.move(to: CGPoint(x: x, y: 6))
                        p.addLine(to: CGPoint(x: x, y: size.height - 6))
                    }
                }
                .stroke(Theme.border, lineWidth: 1)
                if stage != .trace {
                    Self.modelPath(tones, size: size)
                        .trim(from: 0, to: stage == .watch ? modelDrawn : 1)
                        .stroke(Theme.primary.opacity(stage == .watch ? 0.9 : 0.45),
                                style: StrokeStyle(lineWidth: stage == .watch ? 6 : 4, lineCap: .round, lineJoin: .round,
                                                   dash: stage == .watch ? [] : [8, 6]))
                }
                if !stroke.isEmpty {
                    Path { p in
                        p.move(to: stroke[0])
                        for q in stroke.dropFirst() { p.addLine(to: q) }
                    }
                    .stroke(stage == .result ? Theme.muted.opacity(0.7) : Theme.primaryInk,
                            style: StrokeStyle(lineWidth: stage == .result ? 4 : 7, lineCap: .round, lineJoin: .round))
                }
                if stage == .result {
                    ForEach(Array(voice.enumerated()), id: \.offset) { k, levels in
                        Self.columnPath(levels, column: k, of: n, size: size)
                            .stroke((outcome?.said?[safe: k] ?? false) ? Theme.ok : Theme.destructive,
                                    style: StrokeStyle(lineWidth: 3.5, lineCap: .round, lineJoin: .round))
                    }
                }
                if stage == .trace && stroke.isEmpty {
                    VStack(spacing: 6) {
                        Image(systemName: "hand.draw")
                            .font(.system(size: 28, weight: .semibold))
                        Text(L("ここを指でなぞりながら、声に出して言う"))
                            .scaledFont(size: 13, weight: .semibold)
                            .multilineTextAlignment(.center)
                    }
                    .foregroundStyle(Theme.muted)
                    .padding(.horizontal, 16)
                    .allowsHitTesting(false)
                }
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0, coordinateSpace: .local)
                .onChanged { v in drag(v.location, size: size, word: word) }
                .onEnded { _ in lifted(word) })
            .onAppear { padSize = size }
            .onChange(of: size) { _, new in padSize = new }
        }
        .frame(height: 190)
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous)
            .stroke(stage == .trace ? Theme.primary : Theme.border, lineWidth: stage == .trace ? 2 : 1))
        .accessibilityLabel(L("声調をなぞる所"))
        .accessibilityIdentifier("toneTrace.pad")
    }

    /// Per syllable: drawn right, said right.
    private func resultRows(_ word: WordTones, tones: [Int], _ outcome: ToneTrace.Outcome) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(Array(word.syllables.enumerated()), id: \.offset) { k, s in
                let tone = tones[safe: k] ?? s.tone
                HStack(spacing: 10) {
                    Text(verbatim: s.char)
                        .scaledFont(size: 20, weight: .heavy)
                        .foregroundStyle(Theme.foreground)
                        .frame(width: 30)
                    mark(outcome.drawn[safe: k] ?? false, L("なぞり"))
                    if let said = outcome.said {
                        mark(said[safe: k] ?? false, L("声"))
                    }
                    Spacer(minLength: 0)
                    if !(outcome.drawn[safe: k] ?? false) {
                        Text(Self.strokeHint(tone))
                            .scaledFont(size: 12)
                            .foregroundStyle(Theme.muted)
                            .multilineTextAlignment(.trailing)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            HStack(spacing: 12) {
                legend(Theme.primary.opacity(0.6), L("手本"))
                legend(Theme.muted, L("なぞった線"))
                legend(Theme.ok, L("あなたの声"))
            }
            .padding(.top, 2)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.secondary.opacity(0.6), in: .rect(cornerRadius: 14, style: .continuous))
    }

    private func mark(_ ok: Bool, _ name: String) -> some View {
        Label(name, systemImage: ok ? "checkmark.circle.fill" : "xmark.circle.fill")
            .scaledFont(size: 13, weight: .bold)
            .foregroundStyle(ok ? Theme.ok : Theme.destructive)
    }

    private func legend(_ colour: Color, _ text: String) -> some View {
        HStack(spacing: 4) {
            Capsule().fill(colour).frame(width: 14, height: 3)
            Text(text).scaledFont(size: 11).foregroundStyle(Theme.muted)
        }
    }

    @ViewBuilder
    private func controls(_ word: WordTones) -> some View {
        switch stage {
        case .watch:
            HStack(spacing: 12) {
                Button { watch(word) } label: {
                    Label(L("もう一度見る"), systemImage: "play.circle.fill")
                        .scaledFont(size: 15, weight: .bold)
                        .foregroundStyle(Theme.primaryInk)
                        .frame(maxWidth: .infinity, minHeight: 48)
                        .background(Theme.primary.opacity(0.12), in: Capsule())
                }
                .buttonStyle(PressableStyle())
                .accessibilityIdentifier("toneTrace.watch")
                Button { toTrace() } label: {
                    Text(L("なぞってみる"))
                        .scaledFont(size: 15, weight: .bold)
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity, minHeight: 48)
                        .background(Theme.primary, in: Capsule())
                }
                .buttonStyle(PressableStyle())
                .accessibilityIdentifier("toneTrace.toTrace")
            }
            Text(L("手本の声に合わせて線が動きます。上が高い声、下が低い声です。"))
                .scaledFont(size: 13)
                .foregroundStyle(Theme.muted)
                .fixedSize(horizontal: false, vertical: true)
        case .trace:
            if range == nil, preview == nil {
                VoiceRangeCard(recorder: recorder, hasRange: false) { measured in
                    LearnerVoiceRange.save(measured)
                    range = measured
                } onCancel: {}
            }
            Text(traceStatus)
                .scaledFont(size: 14, weight: micProblem == nil ? .regular : .semibold)
                .foregroundStyle(micProblem == nil ? Theme.muted : Theme.destructive)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity)
            if !stroke.isEmpty, recorder.phase != .recording, !judging {
                Button { clearStroke() } label: {
                    Text(L("もう一度なぞる"))
                        .scaledFont(size: 14, weight: .bold)
                        .foregroundStyle(Theme.primaryInk)
                        .frame(maxWidth: .infinity, minHeight: 44)
                }
            }
        case .result:
            HStack(spacing: 12) {
                Button { retry(word) } label: {
                    Text(L("もう一度"))
                        .scaledFont(size: 15, weight: .bold)
                        .foregroundStyle(Theme.primaryInk)
                        .frame(maxWidth: .infinity, minHeight: 48)
                        .background(Theme.primary.opacity(0.12), in: Capsule())
                }
                .buttonStyle(PressableStyle())
                Button(action: next) {
                    Text(index + 1 < words.count ? L("次へ") : L("結果を見る"))
                        .scaledFont(size: 15, weight: .bold)
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity, minHeight: 48)
                        .background(Theme.primary, in: Capsule())
                }
                .buttonStyle(PressableStyle())
                .accessibilityIdentifier("toneTrace.next")
            }
        }
    }

    private var traceStatus: String {
        if let micProblem { return micProblem }
        if judging { return L("聞き取っています…") }
        if recorder.phase == .recording { return L("なぞりながら言ってください。言い終わると止まります") }
        return L("指を置くと、マイクが始まります")
    }

    // MARK: - Summary

    private var summary: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(L("なぞり \(drawnRight) / \(words.count) 語・声 \(saidRight) / \(words.count) 語"))
                .scaledFont(size: 24, weight: .heavy, monospacedDigit: true)
                .foregroundStyle(Theme.foreground)
                .fixedSize(horizontal: false, vertical: true)
            Text(L("声調を手の動きと一緒に覚えると、語の声調を思い出しやすくなります。言う時に、手の形を思い浮かべてみましょう。"))
                .scaledFont(size: 14)
                .foregroundStyle(Theme.muted)
                .fixedSize(horizontal: false, vertical: true)
            Button(action: begin) {
                Text(L("もう一度"))
                    .scaledFont(size: 16, weight: .bold)
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity, minHeight: 50)
                    .background(Theme.primary, in: Capsule())
            }
            .buttonStyle(PressableStyle())
            .accessibilityIdentifier("toneTrace.again")
        }
        .coachCard()
        .accessibilityIdentifier("toneTrace.summary")
    }

    // MARK: - Drawing

    /// The level's height in the pad (5 at the top, 1 at the bottom, a margin each side).
    static func y(_ level: Double, _ height: CGFloat) -> CGFloat {
        inset + (height - 2 * inset) * CGFloat((5 - level) / 4)
    }

    /// The guide lines' margin; the stroke is read with the same (`ToneTrace.columns`).
    static let inset: CGFloat = 18

    /// Levels drawn across one column (a margin each side).
    static func columnPath(_ levels: [Double], column k: Int, of n: Int, size: CGSize) -> Path {
        Path { p in
            guard levels.count > 1, n > 0 else { return }
            let w = size.width / CGFloat(n)
            let x0 = CGFloat(k) * w + w * 0.15, span = w * 0.7
            for (i, v) in levels.enumerated() {
                let pt = CGPoint(x: x0 + span * CGFloat(i) / CGFloat(levels.count - 1), y: y(v, size.height))
                if i == 0 { p.move(to: pt) } else { p.addLine(to: pt) }
            }
        }
    }

    /// The model's line: each syllable's tone shape (as Taiwan says it) in its column, joined.
    static func modelPath(_ tones: [Int], size: CGSize) -> Path {
        Path { p in
            let n = tones.count
            guard n > 0 else { return }
            let w = size.width / CGFloat(n)
            var started = false
            for (k, tone) in tones.enumerated() {
                let levels = ToneVariants.templates[tone] ?? [3, 3]
                let x0 = CGFloat(k) * w + w * 0.15, span = w * 0.7
                for (i, v) in levels.enumerated() {
                    let pt = CGPoint(x: x0 + span * CGFloat(i) / CGFloat(levels.count - 1), y: y(v, size.height))
                    if started { p.addLine(to: pt) } else { p.move(to: pt); started = true }
                }
            }
        }
    }

    static func strokeHint(_ tone: Int) -> String {
        switch tone {
        case 1: L("第1声は、高い所をまっすぐ横に")
        case 2: L("第2声は、真ん中から右上へ上げる")
        case 3: L("第3声は、低い所へ下げる")
        default: L("第4声は、高い所から右下へ一気に")
        }
    }

    // MARK: - Actions

    private func begin() {
        var tones: [WordTones] = []
        if let dex {
            let all = (dex.stickers + Array(dex.bookStickers.values))
                .filter { ($0.word?.language ?? "zh-TW") == "zh-TW" && !$0.id.hasPrefix("sample-") }
                .sorted { $0.takenAt > $1.takenAt }
            tones = all.compactMap { s in
                s.word.flatMap { WordTones.make(headword: $0.headword, zhuyin: $0.readingZhuyin, pinyin: $0.pinyin) }
            }
        }
        words = ToneTrace.pick(tones)
        empty = words.isEmpty
        index = 0
        drawnRight = 0
        saidRight = 0
        finished = false
        startWord()
    }

    private func startWord() {
        recorder.cancel()
        pending = nil
        stroke = []
        outcome = nil
        voice = []
        micProblem = nil
        judging = false
        stage = .watch
        if let word = words[safe: index] { watch(word) }
    }

    private func watch(_ word: WordTones) {
        guard preview == nil else { return }
        stage = .watch
        modelDrawn = 0
        if let data = audio[word.headword] { player.play(data: data) }
        withAnimation(.easeInOut(duration: 0.4 + 0.45 * Double(word.syllables.count))) { modelDrawn = 1 }
    }

    private func toTrace() {
        player.stop()
        stroke = []
        micProblem = nil
        withAnimation(.easeOut(duration: 0.2)) { stage = .trace }
        Task {
            micDenied = !(await VoiceRecorder.requestPermission())
            if micDenied { micProblem = L("マイクの使用が許可されていません。なぞった線だけ確かめます。") }
        }
    }

    private func clearStroke() {
        recorder.cancel()
        stroke = []
        pending = nil
        micProblem = nil
    }

    private func retry(_ word: WordTones) {
        recorder.cancel()
        pending = nil
        stroke = []
        outcome = nil
        voice = []
        micProblem = nil
        watch(word)
    }

    private func next() {
        player.stop()
        if index + 1 < words.count {
            index += 1
            startWord()
        } else {
            finished = true
        }
    }

    /// A finger on the pad: the stroke grows, and the first touch starts the microphone.
    private func drag(_ point: CGPoint, size: CGSize, word: WordTones) {
        guard stage == .trace, !judging, preview == nil, range != nil || micDenied else { return }
        if stroke.isEmpty, !micDenied {
            micProblem = nil
            if recorder.phase != .recording {
                do {
                    try recorder.start { samples in
                        if fingerDown { pending = samples } else { hear(samples, word: word) }
                    }
                } catch {
                    micProblem = L("うまく聞き取れませんでした。静かな所で、少し大きな声ではっきり言ってみてください。")
                }
            }
        }
        fingerDown = true
        stroke.append(CGPoint(x: max(0, min(size.width, point.x)), y: max(0, min(size.height, point.y))))
    }

    /// The finger lifts: a try already ended is read now; without the microphone (not allowed, or it would not start),
    /// the stroke alone.
    private func lifted(_ word: WordTones) {
        fingerDown = false
        guard stage == .trace, preview == nil, !stroke.isEmpty, !judging else { return }
        if let samples = pending {
            pending = nil
            hear(samples, word: word)
        } else if micDenied || recorder.phase != .recording {
            let tones = ToneTrace.said(word)
            let columns = ToneTrace.columns(stroke, size: padSize, count: tones.count, inset: Self.inset)
            finish(word, ToneTrace.Outcome(drawn: tones.indices.map { ToneTrace.fits(columns[safe: $0] ?? nil, tone: tones[$0]) },
                                           said: nil), voice: [])
        }
    }

    private func loadAudio(_ word: WordTones) async {
        guard preview == nil, audio[word.headword] == nil else { return }
        if let data = await SoundService.shared.pronunciationAudio(for: word.headword) {
            audio[word.headword] = data
            if stage == .watch, words[safe: index]?.headword == word.headword { player.play(data: data) }
        }
    }

    /// The try: the stroke's shape per syllable, and the voice's tones (the tone judge, on the phone; nothing kept).
    private func hear(_ samples: [Float], word: WordTones) {
        let tones = ToneTrace.said(word)
        let columns = ToneTrace.columns(stroke, size: padSize, count: tones.count, inset: Self.inset)
        let drawn = tones.indices.map { ToneTrace.fits(columns[safe: $0] ?? nil, tone: tones[$0]) }
        guard let range, let judge = ToneJudge.shared else {
            finish(word, ToneTrace.Outcome(drawn: drawn, said: nil), voice: [])
            return
        }
        judging = true
        let count = tones.count
        Task {
            let measured = await Task.detached(priority: .userInitiated) {
                ProsodyAnalyzer.analyzeWithTrace(samples, syllables: count)
            }.value
            judging = false
            guard words[safe: index]?.headword == word.headword, stage == .trace else { return }
            if let measured { LearnerVoiceRange.heard(measured.take) }
            let take = measured.map { NormalizedSyllable.make($0.take, range: range) } ?? []
            let judged = take.count == count ? judge.judge(take, word: word) : []
            if judged.count == count {
                finish(word, ToneTrace.Outcome(drawn: drawn, said: judged.map { $0.wanted >= ToneTrace.sayLine }),
                       voice: take.map(\.levels))
            } else {
                micProblem = L("声がうまく聞き取れませんでした。なぞった線だけ確かめます。")
                finish(word, ToneTrace.Outcome(drawn: drawn, said: nil), voice: [])
            }
        }
    }

    private func finish(_ word: WordTones, _ o: ToneTrace.Outcome, voice v: [[Double]]) {
        let first = outcome == nil && stage == .trace
        outcome = o
        voice = v
        if first {
            if o.allDrawn { drawnRight += 1 }
            if o.allSaid { saidRight += 1 }
        }
        if o.allDrawn && (o.said == nil || o.allSaid) { Haptics.correct() } else { Haptics.wrong() }
        withAnimation(.easeOut(duration: 0.25)) { stage = .result }
    }
}

/// On the daily practice page: 指でなぞって言う.
struct ToneTraceCard: View {
    @State private var open = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label(L("指でなぞって言う"), systemImage: "hand.draw")
                .scaledFont(size: 15, weight: .bold)
                .foregroundStyle(Theme.foreground)
            Text(L("新しい単語の声調を、指でなぞりながら言います。手の動きと一緒に覚えると、声調と単語を覚えやすくなるという研究があります（6語・約3分）。"))
                .scaledFont(size: 13)
                .foregroundStyle(Theme.muted)
                .fixedSize(horizontal: false, vertical: true)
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
            .accessibilityIdentifier("toneTrace.open")
        }
        .coachCard()
        .sheet(isPresented: $open) {
            ToneTraceView()
        }
    }
}
