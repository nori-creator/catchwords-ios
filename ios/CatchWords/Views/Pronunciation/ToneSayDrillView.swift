import SwiftUI

/// 「声の動かし方の練習」 (`ToneSayDrill`): six words with the slipped syllable's tone next to the same tone as in the
/// slip's word — the slip's word first and again last, the learner's own words and common words between. Each word is
/// played once when it comes up; the learner says it right after the model (「手本」 plays it again) and hears at once
/// what the syllable sounded like (`ToneJudge`): a clear pass, a pass leaning to another tone, or another tone with one
/// line on how to move the voice. A small sketch shows the syllable's pitch, the model's and the try's, on the same
/// 1–5 scale. A pass moves on by itself; a miss is tried again, up to three times.
///
/// Only each item's first try is kept, per pair of tones (`ToneSayRecords`); whether the pair is said well is read
/// from the latest of them (`ToneSayDrill.knows`). The learner's voice is measured on the phone and never kept.
///
/// Opened from the cause of a tone slip (`ToneHeardCard`) and from the daily practice page (`ToneSayCard`).
struct ToneSayDrillView: View {
    let target: ToneSayDrill.Target
    /// The word the slip was in and its syllable: the first and the last item.
    var first: (word: WordTones, syllable: Int)? = nil
    /// Fixed items without sound, for the app's previews: the first is shown, after `last` when given.
    var preview: Fixed? = nil

    struct Fixed {
        var items: [ToneSayDrill.Item]
        var last: Try? = nil
        var tries: Int = 0
    }

    /// What one try showed: the outcome, the tone it sounded most like, and the syllable's pitch (levels 1–5).
    struct Try: Equatable {
        var outcome: ToneSayDrill.Outcome
        var heard: Int
        var levels: [Double]
    }

    /// A word in the model voice, and the target syllable's pitch in it (levels 1–5; nil when it could not be measured).
    private struct Model {
        var said: Data
        var levels: [Double]?
    }

    /// How long a pass stays on screen before the next item.
    private static let passPause = 1.5
    /// After a miss, the model plays again this long after the result shows.
    private static let replayPause = 0.6

    @Environment(\.dismiss) private var dismiss
    @Environment(DexStore.self) private var dex: DexStore?
    @State private var items: [ToneSayDrill.Item] = []
    @State private var index = 0
    @State private var tries = 0
    @State private var last: Try?
    /// Items passed on their first try, and the latest first tries of this pair (with this session's).
    @State private var firstPassed = 0
    @State private var recent: [Bool] = []
    /// The slip's word: its first try at the start, its latest try at the end.
    @State private var slipFirst: ToneSayDrill.Outcome?
    @State private var slipLast: ToneSayDrill.Outcome?
    @State private var player = LabPlayer()
    @State private var models: [String: Model] = [:]
    @State private var finished = false
    @State private var recorder = VoiceRecorder()
    @State private var range: SpeakerRange? = LearnerVoiceRange.current
    @State private var judging = false
    @State private var micProblem: String?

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
            .navigationTitle(L("声の動かし方の練習"))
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
                items = preview.items
                last = preview.last
                tries = preview.tries
            } else {
                begin()
            }
        }
    }

    /// The learner's voice range is needed to read the try (the previews show the microphone as if it were known).
    private var hasRange: Bool { preview != nil || range != nil }

    // MARK: - One item

    private func itemView(_ item: ToneSayDrill.Item) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Text(verbatim: "\(index + 1) / \(items.count)")
                    .scaledFont(size: 14, weight: .bold, monospacedDigit: true)
                    .foregroundStyle(Theme.muted)
                Spacer()
                ToneSayPair(target: target, size: 15)
            }
            ProgressView(value: Double(index), total: Double(max(1, items.count)))
                .tint(Theme.primary)
            wordView(item)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 6)
            if hasRange {
                VStack(spacing: 10) {
                    HStack(spacing: 16) {
                        modelButton(item)
                        micButton(item)
                    }
                    triesDots
                    if last == nil || judging || micProblem != nil {
                        statusLine
                    }
                }
                .frame(maxWidth: .infinity)
            } else {
                rangeStep(item)
            }
            if let last {
                result(item, last)
            }
            if showsNext {
                Button(action: next) {
                    Text(index + 1 < items.count ? L("次へ") : L("結果を見る"))
                        .scaledFont(size: 15, weight: .bold)
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity, minHeight: 48)
                        .background(Theme.primary, in: Capsule())
                }
                .buttonStyle(PressableStyle())
                .accessibilityIdentifier("toneSay.next")
            }
        }
        .task(id: item.id) { await prepare(item) }
    }

    /// The word, pinyin over each character; the syllable to say in the app's blue, each with the tone natives say.
    private func wordView(_ item: ToneSayDrill.Item) -> some View {
        let said = ToneSandhi.surface(item.word)
        return HStack(alignment: .top, spacing: 14) {
            ForEach(Array(item.word.syllables.enumerated()), id: \.offset) { i, syllable in
                let isTarget = i == item.syllable
                VStack(spacing: 4) {
                    Text(verbatim: syllable.pinyin.isEmpty ? " " : syllable.pinyin)
                        .scaledFont(size: 15, weight: isTarget ? .bold : .medium)
                        .foregroundStyle(isTarget ? Theme.primary : Theme.muted)
                    Text(verbatim: syllable.char)
                        .scaledFont(size: 40, weight: .heavy)
                        .foregroundStyle(isTarget ? Theme.primary : Theme.foreground)
                    ToneGlyph(tone: said[safe: i]?.said ?? syllable.tone)
                        .stroke(isTarget ? Theme.primary : Theme.muted,
                                style: StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round))
                        .frame(width: 32, height: 20)
                        .accessibilityHidden(true)
                }
            }
        }
        .accessibilityElement(children: .combine)
    }

    private func modelButton(_ item: ToneSayDrill.Item) -> some View {
        Button {
            if let model = models[item.word.headword] { player.play(data: model.said) }
        } label: {
            Label(L("手本"), systemImage: "speaker.wave.2.fill")
                .scaledFont(size: 15, weight: .bold)
                .foregroundStyle(Theme.primaryInk)
                .padding(.horizontal, 20)
                .frame(minHeight: 48)
                .background(Theme.primary.opacity(0.12), in: Capsule())
        }
        .buttonStyle(PressableStyle())
        .disabled(preview == nil && models[item.word.headword] == nil)
        .accessibilityIdentifier("toneSay.model")
    }

    private func micButton(_ item: ToneSayDrill.Item) -> some View {
        Button {
            toggleMic(item)
        } label: {
            ZStack {
                Circle().fill(recorder.phase == .recording ? Theme.destructive : Theme.primary)
                if judging {
                    ProgressView().tint(.white)
                } else {
                    Image(systemName: recorder.phase == .recording ? "stop.fill" : "mic.fill")
                        .font(.system(size: 20, weight: .semibold))
                        .foregroundStyle(.white)
                }
            }
            .frame(width: 56, height: 56)
        }
        .buttonStyle(PressableStyle(scale: 0.92))
        .disabled(judging || preview != nil || last?.outcome.passes == true || tries >= ToneSayDrill.triesPerItem)
        .accessibilityLabel(recorder.phase == .recording ? L("止める") : L("話す"))
        .accessibilityIdentifier("toneSay.mic")
    }

    /// The tries used on this item, out of `ToneSayDrill.triesPerItem`.
    private var triesDots: some View {
        HStack(spacing: 6) {
            ForEach(0..<ToneSayDrill.triesPerItem, id: \.self) { i in
                Circle()
                    .fill(i < tries ? Theme.primary : Theme.border)
                    .frame(width: 6, height: 6)
            }
        }
        .accessibilityHidden(true)
    }

    /// Under the microphone: what to do, that the try is being read, or what went wrong with the microphone.
    private var statusLine: some View {
        let text: String
        if let micProblem {
            text = micProblem
        } else if judging {
            text = L("聞き取っています…")
        } else {
            text = L("手本のすぐ後に、まねて言ってみましょう")
        }
        return Text(text)
            .scaledFont(size: 14, weight: micProblem == nil ? .regular : .semibold)
            .foregroundStyle(micProblem == nil ? Theme.muted : Theme.destructive)
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity)
    }

    /// Before the voice range is known: the line the app shows where tones cannot be read yet, and the measuring card.
    private func rangeStep(_ item: ToneSayDrill.Item) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                modelButton(item)
                Spacer(minLength: 0)
            }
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

    /// After a miss on the last try, or when the microphone could not be used: the way on.
    private var showsNext: Bool {
        guard !judging else { return false }
        if let last, last.outcome == .miss, tries >= ToneSayDrill.triesPerItem { return true }
        return micProblem != nil && last?.outcome.passes != true
    }

    // MARK: - What the try sounded like

    private func result(_ item: ToneSayDrill.Item, _ t: Try) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: Self.icon(t.outcome))
                    .foregroundStyle(Self.tint(t.outcome))
                    .accessibilityHidden(true)
                Text(line(t))
                    .scaledFont(size: 15, weight: .bold)
                    .foregroundStyle(Theme.foreground)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("toneSay.result")
            }
            if t.outcome == .miss {
                Text(ToneHeardCard.sayHint(target.tone))
                    .scaledFont(size: 14)
                    .foregroundStyle(Theme.foreground)
                    .fixedSize(horizontal: false, vertical: true)
            }
            sketch(item, t)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.secondary.opacity(0.6), in: .rect(cornerRadius: 14, style: .continuous))
    }

    private func line(_ t: Try) -> String {
        switch t.outcome {
        case .clean: L("はっきり\(ToneLabel.name(target.tone))でした")
        case .close: L("合格です。少し\(ToneLabel.name(t.heard))寄りに聞こえました")
        case .miss: L("\(ToneLabel.name(t.heard))に聞こえました。")
        }
    }

    /// The syllable's pitch: the model's (blue) and the try's (the outcome's colour), both on their speaker's own 1–5
    /// scale, so two voices compare directly.
    private func sketch(_ item: ToneSayDrill.Item, _ t: Try) -> some View {
        let model = models[item.word.headword]?.levels ?? ToneVariants.templates[target.tone] ?? []
        let tint = Self.tint(t.outcome)
        return HStack(alignment: .center, spacing: 14) {
            ZStack {
                ForEach([1.0, 3.0, 5.0], id: \.self) { level in
                    ToneSayCurve(levels: [level, level])
                        .stroke(Theme.border, style: StrokeStyle(lineWidth: 1, dash: [3, 4]))
                }
                ToneSayCurve(levels: model)
                    .stroke(Theme.primary, style: StrokeStyle(lineWidth: 3, lineCap: .round, lineJoin: .round))
                ToneSayCurve(levels: t.levels)
                    .stroke(tint, style: StrokeStyle(lineWidth: 3, lineCap: .round, lineJoin: .round))
            }
            .frame(maxWidth: 180)
            .frame(height: 64)
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .background(Theme.card, in: .rect(cornerRadius: 10, style: .continuous))
            VStack(alignment: .leading, spacing: 6) {
                legend(L("手本"), Theme.primary)
                legend(L("あなた"), tint)
            }
            Spacer(minLength: 0)
        }
        .accessibilityHidden(true)
    }

    private func legend(_ name: String, _ color: Color) -> some View {
        HStack(spacing: 6) {
            Capsule().fill(color).frame(width: 16, height: 3)
            Text(name)
                .scaledFont(size: 12, weight: .semibold)
                .foregroundStyle(Theme.muted)
        }
    }

    static func icon(_ outcome: ToneSayDrill.Outcome) -> String {
        switch outcome {
        case .clean, .close: "checkmark.circle.fill"
        case .miss: "xmark.circle.fill"
        }
    }

    static func tint(_ outcome: ToneSayDrill.Outcome) -> Color {
        switch outcome {
        case .clean: Theme.ok
        case .close: Theme.gold
        case .miss: Theme.destructive
        }
    }

    static func name(_ outcome: ToneSayDrill.Outcome) -> String {
        switch outcome {
        case .clean: L("はっきり")
        case .close: L("合格")
        case .miss: L("不正解")
        }
    }

    // MARK: - Saying it

    private func toggleMic(_ item: ToneSayDrill.Item) {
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
                try recorder.start { samples in hear(samples, item) }
            } catch {
                micProblem = L("うまく聞き取れませんでした。静かな所で、少し大きな声ではっきり言ってみてください。")
            }
        }
    }

    /// Measures the try on the phone (nothing is kept or sent) and reads the item's syllable with the tone judge.
    private func hear(_ samples: [Float], _ item: ToneSayDrill.Item) {
        guard let range, let judge = ToneJudge.shared else {
            micProblem = L("うまく聞き取れませんでした。静かな所で、少し大きな声ではっきり言ってみてください。")
            return
        }
        let word = item.word
        let count = word.syllables.count
        judging = true
        Task {
            let measured = await Task.detached(priority: .userInitiated) {
                ProsodyAnalyzer.analyzeWithTrace(samples, syllables: count)
            }.value
            judging = false
            if let measured { LearnerVoiceRange.heard(measured.take) }
            guard isCurrent(item) else { return }
            let take = measured.map { NormalizedSyllable.make($0.take, range: range) } ?? []
            let judged = take.count == count ? judge.judge(take, word: word) : []
            guard item.syllable < judged.count, item.syllable < take.count else {
                micProblem = L("うまく聞き取れませんでした。静かな所で、少し大きな声ではっきり言ってみてください。")
                Haptics.warning()
                return
            }
            let s = judged[item.syllable]
            record(item, Try(outcome: ToneSayDrill.outcome(s, tone: target.tone), heard: s.heard,
                             levels: take[item.syllable].levels))
        }
    }

    /// Shows the try, keeps the item's first try, and moves on after a pass (or plays the model again after a miss).
    private func record(_ item: ToneSayDrill.Item, _ t: Try) {
        tries += 1
        withAnimation(.easeOut(duration: 0.2)) { last = t }
        let passes = t.outcome.passes
        if tries == 1 {
            if passes { firstPassed += 1 }
            if preview == nil {
                ToneSayRecords.add(passes, target: target)
                recent = ToneSayDrill.adding(passes, to: recent)
            }
            if item.id == ToneSayDrill.firstId { slipFirst = t.outcome }
        }
        if item.id == ToneSayDrill.lastId { slipLast = t.outcome }
        let at = tries
        if passes {
            Haptics.correct()
            Task {
                try? await Task.sleep(for: .seconds(Self.passPause))
                guard isCurrent(item), tries == at else { return }
                next()
            }
        } else {
            Haptics.wrong()
            guard tries < ToneSayDrill.triesPerItem, let model = models[item.word.headword] else { return }
            Task {
                try? await Task.sleep(for: .seconds(Self.replayPause))
                guard isCurrent(item), tries == at, recorder.phase != .recording, !judging else { return }
                player.play(data: model.said)
            }
        }
    }

    private func isCurrent(_ item: ToneSayDrill.Item) -> Bool {
        items.indices.contains(index) && items[index].id == item.id
    }

    // MARK: - Summary

    private var summary: some View {
        let known = ToneSayDrill.knows(recent) == true
        return VStack(alignment: .leading, spacing: 14) {
            Text(L("\(firstPassed) / \(items.count) 語 合格（1回目）"))
                .scaledFont(size: 28, weight: .heavy, monospacedDigit: true)
                .foregroundStyle(Theme.foreground)
                .fixedSize(horizontal: false, vertical: true)
            ToneSayPair(target: target, size: 15)
            Label(known ? L("この組み合わせは言えています。ほかの語でも、同じように声を動かしましょう。")
                        : L("まだ揺れがあります。時間を空けてもう一度やると、身に付きます。"),
                  systemImage: known ? "checkmark.seal.fill" : "arrow.triangle.2.circlepath")
                .scaledFont(size: 14, weight: .semibold)
                .foregroundStyle(known ? Theme.ok : Theme.foreground)
                .fixedSize(horizontal: false, vertical: true)
            if let lead = items.first, lead.id == ToneSayDrill.firstId, slipFirst != nil || slipLast != nil {
                slipRow(lead)
            }
            VStack(alignment: .leading, spacing: 8) {
                Text(L("発音のコツ"))
                    .scaledFont(size: 13, weight: .bold)
                    .foregroundStyle(Theme.muted)
                Text(ToneHeardCard.sayHint(target.tone))
                    .scaledFont(size: 14)
                    .foregroundStyle(Theme.foreground)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.secondary.opacity(0.6), in: .rect(cornerRadius: 14, style: .continuous))
            Button(action: begin) {
                Text(L("もう一度"))
                    .scaledFont(size: 16, weight: .bold)
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity, minHeight: 50)
                    .background(Theme.primary, in: Capsule())
            }
            .buttonStyle(PressableStyle())
            .accessibilityIdentifier("toneSay.again")
        }
        .coachCard()
        .accessibilityIdentifier("toneSay.summary")
    }

    /// The slip's word: its first try at the start of the session against its try at the end.
    private func slipRow(_ lead: ToneSayDrill.Item) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(verbatim: lead.word.headword)
                .scaledFont(size: 20, weight: .heavy)
                .foregroundStyle(Theme.foreground)
            HStack(spacing: 12) {
                outcomeBadge(L("最初"), slipFirst)
                Image(systemName: "arrow.right")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(Theme.muted)
                    .accessibilityHidden(true)
                outcomeBadge(L("最後"), slipLast)
                Spacer(minLength: 0)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.secondary.opacity(0.6), in: .rect(cornerRadius: 14, style: .continuous))
        .accessibilityElement(children: .combine)
    }

    private func outcomeBadge(_ when: String, _ outcome: ToneSayDrill.Outcome?) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(when)
                .scaledFont(size: 11, weight: .bold)
                .foregroundStyle(Theme.muted)
            if let outcome {
                Label(Self.name(outcome), systemImage: Self.icon(outcome))
                    .scaledFont(size: 14, weight: .bold)
                    .foregroundStyle(Self.tint(outcome))
            } else {
                Text(verbatim: "–")
                    .scaledFont(size: 14, weight: .bold)
                    .foregroundStyle(Theme.muted)
            }
        }
    }

    // MARK: - Actions

    private func begin() {
        let sources = dex.map { ReviewSpeakView.sources($0) } ?? []
        let words = sources.compactMap { WordTones.make(headword: $0.headword, zhuyin: $0.zhuyin, pinyin: $0.pinyin) }
        var rng = SystemRandomNumberGenerator()
        items = ToneSayDrill.session(target: target, first: first, words: words, using: &rng)
        recent = ToneSayRecords.all[target.key] ?? []
        index = 0
        firstPassed = 0
        slipFirst = nil
        slipLast = nil
        finished = items.isEmpty
        clearTry()
    }

    private func clearTry() {
        recorder.cancel()
        last = nil
        tries = 0
        micProblem = nil
        judging = false
    }

    private func next() {
        player.stop()
        clearTry()
        if index + 1 < items.count {
            index += 1
        } else {
            finished = true
        }
    }

    /// Gets the item's model voice and plays it once, before any try (without a voice — no network — the item still
    /// works: the word and the microphone are there).
    private func prepare(_ item: ToneSayDrill.Item) async {
        guard preview == nil else { return }
        let head = item.word.headword
        if models[head] == nil, let made = await load(item) { models[head] = made }
        guard isCurrent(item), tries == 0, !judging, recorder.phase != .recording, let model = models[head] else { return }
        player.play(data: model.said)
    }

    private func load(_ item: ToneSayDrill.Item) async -> Model? {
        if let clip = await ModelVoice.load(item.word) {
            var levels: [Double]?
            if let range = ToneVariants.range(of: clip.take) {
                let syllables = NormalizedSyllable.make(clip.take, range: range)
                if syllables.indices.contains(item.syllable) { levels = syllables[item.syllable].levels }
            }
            return Model(said: AudioSamples.wav(clip.samples), levels: levels)
        }
        guard let data = await SoundService.shared.pronunciationAudio(for: item.word.headword) else { return nil }
        return Model(said: data, levels: nil)
    }
}

/// The pair of tones practised, in the order said, the one to say in the app's blue: 「第1声 ＋ 第2声」.
struct ToneSayPair: View {
    let target: ToneSayDrill.Target
    var size: CGFloat = 15

    var body: some View {
        HStack(spacing: 6) {
            ForEach(Array(target.order.enumerated()), id: \.offset) { i, part in
                if i > 0 {
                    Image(systemName: "plus")
                        .font(.system(size: size * 0.7, weight: .bold))
                        .foregroundStyle(Theme.muted)
                        .accessibilityHidden(true)
                }
                Text(ToneLabel.name(part.tone))
                    .scaledFont(size: size, weight: part.isTarget ? .heavy : .semibold)
                    .foregroundStyle(part.isTarget ? Theme.primary : Theme.muted)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

/// A syllable's pitch as a line, levels 1 (bottom) to 5 (top), spread over the width.
struct ToneSayCurve: Shape {
    let levels: [Double]

    func path(in rect: CGRect) -> Path {
        let box = rect.insetBy(dx: 2, dy: 2)
        let ys = levels.filter { $0.isFinite }.map { min(5, max(1, $0)) }
        func point(_ i: Int, _ v: Double, of n: Int) -> CGPoint {
            CGPoint(x: box.minX + box.width * CGFloat(i) / CGFloat(max(1, n - 1)),
                    y: box.minY + box.height * CGFloat((5 - v) / 4))
        }
        var p = Path()
        guard let firstLevel = ys.first else { return p }
        guard ys.count > 1 else {
            p.move(to: point(0, firstLevel, of: 2))
            p.addLine(to: point(1, firstLevel, of: 2))
            return p
        }
        for (i, v) in ys.enumerated() {
            if i == 0 { p.move(to: point(i, v, of: ys.count)) } else { p.addLine(to: point(i, v, of: ys.count)) }
        }
        return p
    }
}

/// On the daily practice page: a pair of tones a tone slip was put down to the voice and that the latest first tries
/// do not show as said well (`ToneSayDrill.targetsToTrain`), with the way into its practice.
struct ToneSayCard: View {
    let target: ToneSayDrill.Target
    /// The word the slip was in and its syllable: the practice's first and last item.
    var word: WordTones? = nil
    var syllable: Int = 0
    /// After the practice closes (the page reads the pairs again: this one may be said well now).
    var onDone: () -> Void = {}

    @State private var open = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label(L("声の動かし方の練習"), systemImage: "waveform")
                .scaledFont(size: 15, weight: .bold)
                .foregroundStyle(Theme.foreground)
            ToneSayPair(target: target, size: 20)
            Text(L("声調の組み合わせが同じ語を6つ、手本のすぐ後にまねて言います（約1分）。"))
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
            .accessibilityIdentifier("toneSay.open")
        }
        .coachCard()
        .sheet(isPresented: $open, onDismiss: onDone) {
            ToneSayDrillView(target: target, first: word.map { (word: $0, syllable: syllable) })
        }
    }
}
