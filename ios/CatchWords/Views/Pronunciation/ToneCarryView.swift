import SwiftUI

/// 「つなげても崩れない？」 (`ToneCarry`): five of the learner's words, each said twice from the reading — the word alone,
/// then one of its own chunks — and judged syllable by syllable both times on the phone (`ToneJudge`). The result card
/// puts the two side by side: the syllable that held alone and broke in the chunk, the tone it sounded like, and the
/// tone next to it there. The summary adds the pairs of tones that keep breaking, from these checks and from the
/// review's own tries, with the way into 「声の動かし方の練習」 for the first one.
///
/// No model before a try (the review asks for the word from the reading too); both models can be heard after it. The
/// voice is measured on the phone and never kept; the observations (tones and the words' text) stay on this phone
/// (`ToneCarryRecords`).
///
/// Opened from the daily practice page (`ToneCarryCard`).
struct ToneCarryView: View {
    /// Fixed items without sound, for the app's previews (the first one's result shown when `previewDone` is set).
    var preview: [ToneCarry.Item]? = nil
    var previewDone: Done? = nil
    /// For the previews: the summary of these results.
    var previewResults: [Done]? = nil

    enum Step: Equatable { case word, chunk }

    /// One item's two tries: the verdict, and each syllable's outcome where it was compared (nil elsewhere).
    struct Done: Equatable {
        var item: ToneCarry.Item
        var verdict: ToneCarry.Verdict
        var alone: [ToneSayDrill.Outcome?]
        var inChunk: [ToneSayDrill.Outcome?]
    }

    @Environment(\.dismiss) private var dismiss
    @Environment(DexStore.self) private var dex: DexStore?
    @State private var items: [ToneCarry.Item] = []
    @State private var index = 0
    @State private var step: Step = .word
    @State private var aloneTry: [ToneJudge.Syllable]?
    @State private var done: Done?
    @State private var results: [Done] = []
    @State private var finished = false
    @State private var player = LabPlayer()
    @State private var models: [String: Data] = [:]
    @State private var recorder = VoiceRecorder()
    @State private var range: SpeakerRange? = LearnerVoiceRange.current
    @State private var judging = false
    @State private var micProblem: String?
    @State private var practice: ToneCarry.Context?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if finished {
                        summary
                    } else if items.indices.contains(index) {
                        itemView(items[index])
                    } else {
                        ProgressView().frame(maxWidth: .infinity, minHeight: 120)
                    }
                }
                .padding(16)
            }
            .background(Theme.background.ignoresSafeArea())
            .navigationTitle(L("つなげても崩れない？"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button(L("閉じる")) { dismiss() }
                }
            }
            .onDisappear {
                player.stop()
                recorder.cancel()
            }
        }
        .task {
            guard items.isEmpty else { return }
            if let preview {
                items = preview
                done = previewDone
                if previewDone != nil { step = .chunk }
                if let previewResults {
                    results = previewResults
                    finished = true
                }
            } else {
                begin()
            }
        }
        .sheet(item: $practice) { c in
            ToneSayDrillView(target: c.target, first: chunkWord(c.example).map { (word: $0, syllable: c.example.chunkSyllable) })
        }
    }

    private var hasRange: Bool { preview != nil || range != nil }

    // MARK: - One item

    private func itemView(_ item: ToneCarry.Item) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Text(verbatim: "\(index + 1) / \(items.count)")
                    .scaledFont(size: 14, weight: .bold, monospacedDigit: true)
                    .foregroundStyle(Theme.muted)
                Spacer()
                stepTabs
            }
            ProgressView(value: Double(index) + (step == .chunk ? 0.5 : 0), total: Double(max(1, items.count)))
                .tint(Theme.primary)
            if let done {
                resultCard(done)
            } else {
                prompt(item)
                if hasRange {
                    VStack(spacing: 10) {
                        micButton(item)
                        statusLine
                    }
                    .frame(maxWidth: .infinity)
                } else {
                    rangeStep
                }
            }
        }
    }

    /// ① 単語だけ ② チャンクで — the step being said in the app's blue.
    private var stepTabs: some View {
        HStack(spacing: 6) {
            stepTab(L("① 単語だけ"), on: step == .word && done == nil)
            Image(systemName: "chevron.right")
                .font(.system(size: 10, weight: .bold))
                .foregroundStyle(Theme.muted)
                .accessibilityHidden(true)
            stepTab(L("② チャンクで"), on: step == .chunk && done == nil)
        }
    }

    private func stepTab(_ text: String, on: Bool) -> some View {
        Text(text)
            .scaledFont(size: 12, weight: .bold)
            .foregroundStyle(on ? .white : Theme.muted)
            .padding(.horizontal, 10)
            .frame(minHeight: 26)
            .background(on ? Theme.primary : Theme.secondary, in: Capsule())
    }

    /// What to say now: the word alone, or the chunk with the word's characters in the app's blue.
    private func prompt(_ item: ToneCarry.Item) -> some View {
        let word = step == .word
        let shown = word ? item.word : item.chunk
        let blue: Set<Int> = word ? Set(item.word.syllables.indices)
                                  : Set(item.offset..<(item.offset + item.word.syllables.count))
        return VStack(spacing: 12) {
            Text(word ? L("この単語だけを言いましょう") : L("次は、チャンクの中で言いましょう"))
                .scaledFont(size: 14, weight: .semibold)
                .foregroundStyle(Theme.muted)
            ToneCarryLine(word: shown, blue: blue, size: shown.syllables.count > 4 ? 32 : 40)
            let meaning = word ? item.meaning : item.chunkMeaning
            if !meaning.isEmpty {
                Text(meaning)
                    .scaledFont(size: 14)
                    .foregroundStyle(Theme.muted)
                    .multilineTextAlignment(.center)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 18)
        .padding(.horizontal, 12)
        .background(Theme.card, in: .rect(cornerRadius: 20, style: .continuous))
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("toneCarry.prompt")
    }

    private func micButton(_ item: ToneCarry.Item) -> some View {
        Button {
            toggleMic(item)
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
            .frame(width: 64, height: 64)
        }
        .buttonStyle(PressableStyle(scale: 0.92))
        .disabled(judging || preview != nil)
        .accessibilityLabel(recorder.phase == .recording ? L("止める") : L("話す"))
        .accessibilityIdentifier("toneCarry.mic")
    }

    private var statusLine: some View {
        let text: String
        if let micProblem {
            text = micProblem
        } else if judging {
            text = L("聞き取っています…")
        } else if recorder.phase == .recording {
            text = L("言い終わったら止めましょう")
        } else {
            text = L("手本は言った後に聞けます。まず読みを見て言ってみましょう")
        }
        return Text(text)
            .scaledFont(size: 14, weight: micProblem == nil ? .regular : .semibold)
            .foregroundStyle(micProblem == nil ? Theme.muted : Theme.destructive)
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity)
    }

    private var rangeStep: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label(L("声の高さを一度はかると、声調も確かめます"), systemImage: "waveform.path.ecg")
                .scaledFont(size: 13, weight: .semibold)
                .foregroundStyle(Theme.primaryInk)
                .fixedSize(horizontal: false, vertical: true)
            VoiceRangeCard(recorder: recorder, hasRange: false) { measured in
                LearnerVoiceRange.save(measured)
                range = measured
            } onCancel: {}
        }
    }

    // MARK: - The two tries side by side

    private func resultCard(_ d: Done) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: Self.icon(d.verdict))
                    .foregroundStyle(Self.tint(d.verdict))
                    .accessibilityHidden(true)
                Text(Self.headline(d))
                    .scaledFont(size: 16, weight: .bold)
                    .foregroundStyle(Theme.foreground)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("toneCarry.verdict")
            }
            row(L("単語だけ"), word: d.item.word, marks: d.alone, model: d.item.word)
            row(L("チャンクの中"), word: d.item.chunk, marks: d.inChunk, model: d.item.chunk)
            if let tip = Self.tip(d) {
                Text(tip)
                    .scaledFont(size: 14)
                    .foregroundStyle(Theme.foreground)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Theme.secondary.opacity(0.6), in: .rect(cornerRadius: 14, style: .continuous))
            }
            Button(action: next) {
                Text(index + 1 < items.count ? L("次へ") : L("結果を見る"))
                    .scaledFont(size: 15, weight: .bold)
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity, minHeight: 48)
                    .background(Theme.primary, in: Capsule())
            }
            .buttonStyle(PressableStyle())
            .accessibilityIdentifier("toneCarry.next")
        }
        .coachCard()
    }

    /// One try: its label, the characters with a mark under each compared one, and its model.
    private func row(_ label: String, word: WordTones, marks: [ToneSayDrill.Outcome?], model: WordTones) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(label)
                    .scaledFont(size: 12, weight: .bold)
                    .foregroundStyle(Theme.muted)
                Spacer()
                Button {
                    play(model)
                } label: {
                    Label(L("手本"), systemImage: "speaker.wave.2.fill")
                        .scaledFont(size: 13, weight: .bold)
                        .foregroundStyle(Theme.primaryInk)
                        .padding(.horizontal, 12)
                        .frame(minHeight: 32)
                        .background(Theme.primary.opacity(0.12), in: Capsule())
                }
                .buttonStyle(PressableStyle())
                .disabled(preview != nil)
            }
            HStack(alignment: .top, spacing: 10) {
                ForEach(Array(word.syllables.enumerated()), id: \.offset) { i, syllable in
                    let mark = marks[safe: i] ?? nil
                    VStack(spacing: 3) {
                        Text(verbatim: syllable.pinyin.isEmpty ? " " : syllable.pinyin)
                            .scaledFont(size: 12, weight: .medium)
                            .foregroundStyle(Theme.muted)
                        Text(verbatim: syllable.char)
                            .scaledFont(size: 28, weight: .heavy)
                            .foregroundStyle(mark == nil ? Theme.muted : Theme.foreground)
                        Group {
                            if let mark {
                                Image(systemName: ToneSayDrillView.icon(mark))
                                    .foregroundStyle(ToneSayDrillView.tint(mark))
                            } else {
                                Image(systemName: "circle.fill").opacity(0)
                            }
                        }
                        .font(.system(size: 14, weight: .bold))
                        .accessibilityHidden(true)
                    }
                }
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.card, in: .rect(cornerRadius: 14, style: .continuous))
    }

    static func icon(_ v: ToneCarry.Verdict) -> String {
        switch v {
        case .holds: "checkmark.circle.fill"
        case .breaksInChunk: "link.badge.plus"
        case .breaksAlone: "exclamationmark.circle.fill"
        }
    }

    static func tint(_ v: ToneCarry.Verdict) -> Color {
        switch v {
        case .holds: Theme.ok
        case .breaksInChunk: Theme.destructive
        case .breaksAlone: Theme.gold
        }
    }

    /// The card's first line.
    static func headline(_ d: Done) -> String {
        switch d.verdict {
        case .holds:
            return L("つなげても崩れませんでした")
        case .breaksInChunk(let k, let heard):
            let char = d.item.word.syllables[safe: k]?.char ?? ""
            return L("単語だけなら言えていますが、チャンクの中で「\(char)」が\(ToneLabel.name(heard))に聞こえました")
        case .breaksAlone(let k, let heard):
            let char = d.item.word.syllables[safe: k]?.char ?? ""
            return L("単語だけでも「\(char)」が\(ToneLabel.name(heard))に聞こえました")
        }
    }

    /// Under a break: where it broke (the tone next to it) and how to say the syllable.
    static func tip(_ d: Done) -> String? {
        switch d.verdict {
        case .holds:
            return nil
        case .breaksInChunk(let k, _):
            let said = ToneSandhi.surface(d.item.word)
            guard let tone = said[safe: k]?.said else { return nil }
            let (before, after) = ToneCarry.neighbours(d.item, k: k)
            let place: String
            if (1...4).contains(after), [2, 3].contains(tone), [1, 4].contains(after) {
                place = L("後ろに\(ToneLabel.name(after))が続くと、崩れやすい組み合わせです。")
            } else if (1...4).contains(before) {
                place = L("前の\(ToneLabel.name(before))に引っぱられています。")
            } else if (1...4).contains(after) {
                place = L("後ろの\(ToneLabel.name(after))に引っぱられています。")
            } else {
                place = ""
            }
            return place + ToneHeardCard.sayHint(tone)
        case .breaksAlone(let k, _):
            let said = ToneSandhi.surface(d.item.word)
            guard let tone = said[safe: k]?.said else { return nil }
            return L("まず単語だけで言えるようにしましょう。") + ToneHeardCard.sayHint(tone)
        }
    }

    // MARK: - Summary

    private var summary: some View {
        let held = results.filter { $0.verdict == .holds }.count
        let contexts = ToneCarry.contexts(ToneCarryRecords.all + reviewObservations).filter { $0.breaks > 0 }
        return VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 14) {
                Text(L("\(held) / \(results.count) 語 つなげても崩れませんでした"))
                    .scaledFont(size: 26, weight: .heavy, monospacedDigit: true)
                    .foregroundStyle(Theme.foreground)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("toneCarry.summary")
                VStack(spacing: 8) {
                    ForEach(Array(results.enumerated()), id: \.offset) { _, d in
                        summaryRow(d)
                    }
                }
            }
            .coachCard()
            if !contexts.isEmpty {
                VStack(alignment: .leading, spacing: 12) {
                    Text(L("崩れやすい組み合わせ"))
                        .scaledFont(size: 15, weight: .bold)
                        .foregroundStyle(Theme.foreground)
                    Text(L("単語だけなら言えた語が、チャンクの中で崩れた回数です（この練習と、復習で言ったチャンクから）。"))
                        .scaledFont(size: 13)
                        .foregroundStyle(Theme.muted)
                        .fixedSize(horizontal: false, vertical: true)
                    ForEach(contexts.prefix(3)) { c in
                        HStack {
                            ToneSayPair(target: c.target, size: 16)
                            Spacer()
                            Text(L("\(c.tries)回中\(c.breaks)回"))
                                .scaledFont(size: 14, weight: .bold, monospacedDigit: true)
                                .foregroundStyle(c.weak ? Theme.destructive : Theme.muted)
                        }
                    }
                    if let first = contexts.first, chunkWord(first.example) != nil {
                        Button {
                            practice = first
                        } label: {
                            Label(L("この組み合わせを練習する"), systemImage: "waveform")
                                .scaledFont(size: 15, weight: .bold)
                                .foregroundStyle(Theme.primaryInk)
                                .frame(maxWidth: .infinity, minHeight: 48)
                                .background(Theme.primary.opacity(0.12), in: Capsule())
                        }
                        .buttonStyle(PressableStyle())
                        .accessibilityIdentifier("toneCarry.practice")
                    }
                }
                .coachCard()
            }
            Button(action: begin) {
                Text(L("もう一度"))
                    .scaledFont(size: 16, weight: .bold)
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity, minHeight: 50)
                    .background(Theme.primary, in: Capsule())
            }
            .buttonStyle(PressableStyle())
            .accessibilityIdentifier("toneCarry.again")
        }
    }

    private func summaryRow(_ d: Done) -> some View {
        HStack(spacing: 10) {
            Image(systemName: Self.icon(d.verdict))
                .foregroundStyle(Self.tint(d.verdict))
                .accessibilityHidden(true)
            Text(verbatim: d.item.word.headword)
                .scaledFont(size: 17, weight: .heavy)
                .foregroundStyle(Theme.foreground)
            Image(systemName: "arrow.right")
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(Theme.muted)
                .accessibilityHidden(true)
            Text(verbatim: d.item.chunk.headword)
                .scaledFont(size: 17, weight: .semibold)
                .foregroundStyle(Theme.foreground)
            Spacer(minLength: 0)
            Text(Self.shortVerdict(d.verdict))
                .scaledFont(size: 12, weight: .bold)
                .foregroundStyle(Self.tint(d.verdict))
        }
        .accessibilityElement(children: .combine)
    }

    static func shortVerdict(_ v: ToneCarry.Verdict) -> String {
        switch v {
        case .holds: L("崩れない")
        case .breaksInChunk: L("つなげると崩れる")
        case .breaksAlone: L("単語から")
        }
    }

    // MARK: - Data

    private var sources: [ReviewSpeak.Source] { dex.map { ReviewSpeakView.sources($0) } ?? [] }

    private var reviewObservations: [ToneCarry.Observation] {
        ToneCarry.observations(history: PronunciationHistory.everything(), sources: sources)
    }

    /// The chunk an observation was in, with its reading (from the learner's words).
    private func chunkWord(_ o: ToneCarry.Observation) -> WordTones? {
        if let item = (items + results.map(\.item)).first(where: { $0.chunk.headword == o.chunk }) { return item.chunk }
        for s in sources {
            if let p = s.chunks.first(where: { $0.text == o.chunk }) {
                return WordTones.make(headword: p.text, zhuyin: p.zhuyin, pinyin: p.pinyin)
            }
        }
        return nil
    }

    // MARK: - Actions

    private func begin() {
        var rng = SystemRandomNumberGenerator()
        items = ToneCarry.session(sources, using: &rng)
        index = 0
        results = []
        finished = items.isEmpty
        clear()
    }

    private func clear() {
        recorder.cancel()
        step = .word
        aloneTry = nil
        done = nil
        micProblem = nil
        judging = false
    }

    private func next() {
        player.stop()
        if let done { results.append(done) }
        clear()
        if index + 1 < items.count {
            index += 1
        } else {
            finished = true
        }
    }

    private func play(_ word: WordTones) {
        if let data = models[word.headword] {
            player.play(data: data)
            return
        }
        Task {
            var data: Data?
            if let clip = await ModelVoice.load(word) {
                data = AudioSamples.wav(clip.samples)
            } else {
                data = await SoundService.shared.pronunciationAudio(for: word.headword)
            }
            guard let data else { return }
            models[word.headword] = data
            player.play(data: data)
        }
    }

    private func toggleMic(_ item: ToneCarry.Item) {
        if recorder.phase == .recording {
            recorder.stop()
            return
        }
        player.stop()
        micProblem = nil
        Task {
            guard await VoiceRecorder.requestPermission() else {
                micProblem = L("マイクの使用が許可されていません。設定でマイクをオンにすると、発音をチェックできます。")
                return
            }
            do {
                let said = step
                try recorder.start { samples in hear(samples, item, step: said) }
            } catch {
                micProblem = L("うまく聞き取れませんでした。静かな所で、少し大きな声ではっきり言ってみてください。")
            }
        }
    }

    /// Measures the try on the phone (nothing is kept or sent) and judges it syllable by syllable.
    private func hear(_ samples: [Float], _ item: ToneCarry.Item, step said: Step) {
        guard let range, let judge = ToneJudge.shared else {
            micProblem = L("うまく聞き取れませんでした。静かな所で、少し大きな声ではっきり言ってみてください。")
            return
        }
        let word = said == .word ? item.word : item.chunk
        let count = word.syllables.count
        judging = true
        Task {
            let measured = await Task.detached(priority: .userInitiated) {
                ProsodyAnalyzer.analyzeWithTrace(samples, syllables: count)
            }.value
            judging = false
            if let measured { LearnerVoiceRange.heard(measured.take) }
            guard items.indices.contains(index), items[index].id == item.id, step == said, done == nil else { return }
            let take = measured.map { NormalizedSyllable.make($0.take, range: range) } ?? []
            let judged = take.count == count ? judge.judge(take, word: word) : []
            guard judged.count == count else {
                micProblem = L("うまく聞き取れませんでした。静かな所で、少し大きな声ではっきり言ってみてください。")
                Haptics.warning()
                return
            }
            if said == .word {
                aloneTry = judged
                Haptics.selection()
                withAnimation(.easeOut(duration: 0.25)) { step = .chunk }
                return
            }
            guard let aloneTry, let result = ToneCarry.judge(item, alone: aloneTry, inChunk: judged) else { return }
            ToneCarryRecords.add(result.observations)
            let tones = ToneSandhi.surface(item.word).map(\.said)
            var alone = [ToneSayDrill.Outcome?](repeating: nil, count: item.word.syllables.count)
            var inside = [ToneSayDrill.Outcome?](repeating: nil, count: item.chunk.syllables.count)
            for k in item.compared {
                alone[k] = ToneCarry.outcome(aloneTry[k], tone: tones[k])
                inside[item.offset + k] = ToneCarry.outcome(judged[item.offset + k], tone: tones[k])
            }
            switch result.verdict {
            case .holds: Haptics.success()
            case .breaksInChunk, .breaksAlone: Haptics.warning()
            }
            withAnimation(.easeOut(duration: 0.25)) {
                done = Done(item: item, verdict: result.verdict, alone: alone, inChunk: inside)
            }
        }
    }
}

/// A word or chunk, pinyin over each character, the characters in `blue` in the app's blue with their tone's shape
/// under them (the tone natives say there).
struct ToneCarryLine: View {
    let word: WordTones
    var blue: Set<Int> = []
    var size: CGFloat = 40

    var body: some View {
        let said = ToneSandhi.surface(word)
        HStack(alignment: .top, spacing: size * 0.3) {
            ForEach(Array(word.syllables.enumerated()), id: \.offset) { i, syllable in
                let on = blue.contains(i)
                VStack(spacing: 4) {
                    Text(verbatim: syllable.pinyin.isEmpty ? " " : syllable.pinyin)
                        .scaledFont(size: size * 0.36, weight: on ? .bold : .medium)
                        .foregroundStyle(on ? Theme.primary : Theme.muted)
                    Text(verbatim: syllable.char)
                        .scaledFont(size: size, weight: .heavy)
                        .foregroundStyle(on ? Theme.primary : Theme.foreground)
                    ToneGlyph(tone: said[safe: i]?.said ?? syllable.tone)
                        .stroke(on ? Theme.primary : Theme.muted,
                                style: StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round))
                        .frame(width: size * 0.8, height: size * 0.5)
                        .accessibilityHidden(true)
                }
            }
        }
        .accessibilityElement(children: .combine)
    }
}

/// On the daily practice page: the carry-over check, with the pair of tones that broke most in the review's chunks
/// when there is one. Hidden while none of the learner's words has a chunk to check it in.
struct ToneCarryCard: View {
    let words: [ReviewSpeak.Source]
    let history: [String: [PronunciationHistory.Attempt]]
    var onDone: () -> Void = {}

    @State private var open = false

    var body: some View {
        if !ToneCarry.items(words).isEmpty {
            let weak = ToneCarry.contexts(ToneCarryRecords.all + ToneCarry.observations(history: history, sources: words))
                .first { $0.weak }
            VStack(alignment: .leading, spacing: 12) {
                Label(L("つなげても崩れない？"), systemImage: "link")
                    .scaledFont(size: 15, weight: .bold)
                    .foregroundStyle(Theme.foreground)
                Text(L("単語だけなら言えても、チャンクにつなげると声調が崩れることがあります。5語を「単語だけ → チャンクの中」の順に言って、崩れる所を見つけます（約2分）。"))
                    .scaledFont(size: 13)
                    .foregroundStyle(Theme.muted)
                    .fixedSize(horizontal: false, vertical: true)
                if let weak {
                    HStack {
                        Text(L("崩れやすい組み合わせ"))
                            .scaledFont(size: 12, weight: .bold)
                            .foregroundStyle(Theme.muted)
                        ToneSayPair(target: weak.target, size: 14)
                        Spacer(minLength: 0)
                        Text(L("\(weak.tries)回中\(weak.breaks)回"))
                            .scaledFont(size: 12, weight: .bold, monospacedDigit: true)
                            .foregroundStyle(Theme.destructive)
                    }
                    .accessibilityElement(children: .combine)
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
                .accessibilityIdentifier("toneCarry.open")
            }
            .coachCard()
            .sheet(isPresented: $open, onDismiss: onDone) {
                ToneCarryView()
            }
        }
    }
}
