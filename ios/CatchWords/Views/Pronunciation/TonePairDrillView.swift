import SwiftUI

/// 「聞き分けの練習」 (`TonePairDrill`): ten questions on one pair of tones — hear a word, say which of the two tones it
/// was, and see at once. One-syllable real words in the AI voice, and the learner's own words with one syllable either
/// as natives say it or moved to the other tone. After each answer: what was played (for a moved syllable, the word's
/// real tone too, so the wrong one is not learned) and 「聞き比べる」. A 2nd or 3rd tone starts with its melody widened and
/// comes back to natural as the learner answers right (聞き分け 2.0, `ToneFading`). Answers to the natural voice go into
/// the same listening counts as 聞き分け; whether the pair is heard now is read from the latest of them
/// (`ToneTriage.hearsPair`).
///
/// Opened from the cause of a tone slip (`ToneHeardCard`) and from the daily practice page (`TonePairCard`).
struct TonePairDrillView: View {
    /// The pair, lower tone first.
    let a: Int
    let b: Int
    /// The word the slip was in: the first of the learner's own words asked.
    var first: WordTones? = nil
    /// Fixed questions without sound, for the app's previews: the first is shown, answered with `chosen` when given.
    var preview: Fixed? = nil

    struct Fixed {
        var questions: [TonePairDrill.Question]
        var chosen: Int?
    }

    @Environment(\.dismiss) private var dismiss
    @Environment(DexStore.self) private var dex: DexStore?
    @State private var questions: [TonePairDrill.Question] = []
    @State private var index = 0
    @State private var chosen: Int?
    @State private var right = 0
    @State private var stats = ListeningRecords.current
    @State private var player = LabPlayer()
    @State private var clips: [String: Clips] = [:]
    @State private var loading = false
    @State private var failed = false
    @State private var finished = false
    /// Where the pair is in 聞き分け 2.0: the step the next question is made at.
    @State private var fading = ToneFading.State(step: 0)

    /// A question's two versions: the one played, and the same in the pair's other tone (for 「聞き比べる」), both made
    /// at `step` (0: the natural voice) — or at a lower step, or natural, where the tone judge would not take the widened
    /// tone for its own (`ToneFading.keeps`). The label and the listening counts go by `step` alone, so neither tells
    /// which tone was played.
    private struct Clips {
        var played: Data
        var other: Data?
        var step = 0
    }

    init(pair: (Int, Int), first: WordTones? = nil, preview: Fixed? = nil) {
        a = min(pair.0, pair.1)
        b = max(pair.0, pair.1)
        self.first = first
        self.preview = preview
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if finished {
                        summary
                    } else if questions.indices.contains(index) {
                        question(questions[index])
                    } else if failed {
                        Text(L("音声を読み込めませんでした"))
                            .scaledFont(size: 14, weight: .semibold)
                            .foregroundStyle(Theme.destructive)
                            .coachCard()
                    } else {
                        ProgressView().frame(maxWidth: .infinity, minHeight: 120)
                    }
                }
                .padding(16)
            }
            .background(Theme.background.ignoresSafeArea())
            .navigationTitle(L("聞き分けの練習"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button(L("閉じる")) { dismiss() }
                }
            }
            .onDisappear { player.stop() }
        }
        .task {
            guard questions.isEmpty else { return }
            if let preview {
                questions = preview.questions
                for q in preview.questions { clips[q.id] = Clips(played: Data(), other: nil) }
                chosen = preview.chosen
            } else {
                begin()
            }
        }
    }

    // MARK: - One question

    private func question(_ q: TonePairDrill.Question) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Text(verbatim: "\(index + 1) / \(questions.count)")
                    .scaledFont(size: 14, weight: .bold, monospacedDigit: true)
                    .foregroundStyle(Theme.muted)
                Spacer()
                Text(L("\(ToneLabel.name(a))と\(ToneLabel.name(b))"))
                    .scaledFont(size: 13, weight: .semibold)
                    .foregroundStyle(Theme.muted)
            }
            ProgressView(value: Double(index), total: Double(max(1, questions.count)))
                .tint(Theme.primary)
            if let step = clips[q.id]?.step, step > 0 {
                // Shown at every question of the step, whichever tone is played: it does not give the answer away.
                Label(L("声の上がり下がりを大きくしています（自然な声まで あと\(step)段）"), systemImage: "waveform.path")
                    .scaledFont(size: 13, weight: .semibold)
                    .foregroundStyle(Theme.primaryInk)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("tonePair.widened")
            }
            VStack(spacing: 10) {
                if case .own(let word, let k, _) = q.kind {
                    ownWord(word, k)
                }
                Button { Task { await play(q) } } label: {
                    ZStack {
                        Circle().fill(Theme.primary)
                        if loading {
                            ProgressView().tint(.white)
                        } else {
                            Image(systemName: "speaker.wave.2.fill")
                                .font(.system(size: 34, weight: .semibold))
                                .foregroundStyle(.white)
                        }
                    }
                    .frame(width: 96, height: 96)
                    .shadow(color: Theme.primary.opacity(0.3), radius: 10, y: 4)
                }
                .buttonStyle(PressableStyle(scale: 0.92))
                .accessibilityLabel(L("もう一度聞く"))
                .accessibilityIdentifier("tonePair.play")
                Text(prompt(q))
                    .scaledFont(size: 14, weight: .semibold)
                    .foregroundStyle(Theme.muted)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity)
            HStack(spacing: 12) {
                choiceButton(q, tone: a)
                choiceButton(q, tone: b)
            }
            if let chosen {
                feedback(q, chosen)
            }
        }
        .task(id: q.id) { await play(q) }
    }

    /// One of the learner's words, without its reading (the reading would give the answer away), the syllable asked
    /// in the app's blue.
    private func ownWord(_ word: WordTones, _ k: Int) -> some View {
        HStack(spacing: 2) {
            ForEach(Array(word.syllables.enumerated()), id: \.offset) { i, syllable in
                Text(verbatim: syllable.char)
                    .scaledFont(size: 34, weight: .heavy)
                    .foregroundStyle(i == k ? Theme.primary : Theme.foreground)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private func prompt(_ q: TonePairDrill.Question) -> String {
        if chosen != nil { return L("もう一度聞く") }
        if case .own = q.kind { return L("青い字は、どっちの声調？") }
        return L("聞こえたのはどっち？")
    }

    private func choiceButton(_ q: TonePairDrill.Question, tone: Int) -> some View {
        let answered = chosen != nil
        let isAnswer = tone == q.tone
        let isChosen = tone == chosen
        let tint: Color = !answered ? Theme.primaryInk : isAnswer ? Theme.ok : isChosen ? Theme.destructive : Theme.muted
        let edge: Color = !answered ? Theme.border : isAnswer ? Theme.ok : isChosen ? Theme.destructive : Theme.border
        return Button {
            answer(q, tone)
        } label: {
            VStack(spacing: 6) {
                if case .set(_, let played, let other) = q.kind {
                    let c = isAnswer ? played : other
                    ZhuyinWordView(headword: c.text, zhuyin: c.zhuyin, size: 30, weight: .heavy, pinyin: c.pinyin,
                                   language: "zh-TW")
                }
                ToneGlyph(tone: tone)
                    .stroke(tint, style: StrokeStyle(lineWidth: 3, lineCap: .round, lineJoin: .round))
                    .frame(width: 40, height: 26)
                    .accessibilityHidden(true)
                Text(ToneLabel.name(tone))
                    .scaledFont(size: 13, weight: .bold)
                    .foregroundStyle(tint)
            }
            .frame(maxWidth: .infinity, minHeight: 104)
            .padding(.vertical, 8)
            .background(Theme.card, in: .rect(cornerRadius: 18, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous)
                .stroke(edge, lineWidth: answered && (isAnswer || isChosen) ? 3 : 1))
        }
        .buttonStyle(PressableStyle())
        .disabled(answered || clips[q.id] == nil)
        .accessibilityIdentifier("tonePair.choice.\(tone)")
    }

    private func feedback(_ q: TonePairDrill.Question, _ chosen: Int) -> some View {
        let ok = chosen == q.tone
        return VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: ok ? "checkmark.circle.fill" : "xmark.circle.fill")
                    .foregroundStyle(ok ? Theme.ok : Theme.destructive)
                Text(ok ? L("正解！") : L("聞こえたのは\(ToneLabel.name(q.tone))でした"))
                    .scaledFont(size: 15, weight: .bold)
                    .foregroundStyle(Theme.foreground)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if case .own(let word, let k, let moved) = q.kind, moved {
                // The version played had the wrong tone on purpose: say the word's real one.
                let char = word.syllables[safe: k]?.char ?? ""
                Text(L("「\(char)」を\(ToneLabel.name(q.tone))に変えた音でした。この語では\(ToneLabel.name(q.other))で言います。"))
                    .scaledFont(size: 13)
                    .foregroundStyle(Theme.foreground)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: 10) {
                if clips[q.id] != nil {
                    Button {
                        Task { await compare(q) }
                    } label: {
                        Label(L("聞き比べる"), systemImage: "play.circle.fill")
                            .scaledFont(size: 14, weight: .bold)
                            .foregroundStyle(Theme.primaryInk)
                            .frame(maxWidth: .infinity, minHeight: 48)
                            .background(Theme.primary.opacity(0.12), in: Capsule())
                    }
                    .buttonStyle(PressableStyle())
                    .accessibilityIdentifier("tonePair.compare")
                }
                Button(action: next) {
                    Text(index + 1 < questions.count ? L("次へ") : L("結果を見る"))
                        .scaledFont(size: 15, weight: .bold)
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity, minHeight: 48)
                        .background(Theme.primary, in: Capsule())
                }
                .buttonStyle(PressableStyle())
                .accessibilityIdentifier("tonePair.next")
            }
            if case .reference = q.voice {
                ReferenceVoiceCredit()
            }
        }
        .coachCard()
    }

    // MARK: - Summary

    private var summary: some View {
        let heard = ToneTriage.hearsPair(stats, a, b) == true
        return VStack(alignment: .leading, spacing: 14) {
            Text(L("\(right) / \(questions.count) 問正解"))
                .scaledFont(size: 28, weight: .heavy, monospacedDigit: true)
                .foregroundStyle(Theme.foreground)
            Label(heard ? L("\(ToneLabel.name(a))と\(ToneLabel.name(b))は、聞き分けられています。次は、手本のすぐ後にまねて言ってみましょう。")
                        : L("\(ToneLabel.name(a))と\(ToneLabel.name(b))に、まだ取り違えがあります。時間を空けてもう一度やると、身に付きます。"),
                  systemImage: heard ? "checkmark.seal.fill" : "ear")
                .scaledFont(size: 14, weight: .semibold)
                .foregroundStyle(heard ? Theme.ok : Theme.foreground)
                .fixedSize(horizontal: false, vertical: true)
            if ToneFading.applies(to: a, b) {
                Text(fading.step > 0
                     ? L("次も、上がり下がりを大きくした声から始めます（自然な声まで あと\(fading.step)段）。2問続けて正解すると、自然な声に近づきます。")
                     : L("自然な声まで戻りました。ここからの答えで、聞き分けられているかを見ます。"))
                    .scaledFont(size: 13)
                    .foregroundStyle(Theme.muted)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("tonePair.fading")
            }
            Button(action: begin) {
                Text(L("もう一度"))
                    .scaledFont(size: 16, weight: .bold)
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity, minHeight: 50)
                    .background(Theme.primary, in: Capsule())
            }
            .buttonStyle(PressableStyle())
            .accessibilityIdentifier("tonePair.again")
        }
        .coachCard()
        .accessibilityIdentifier("tonePair.summary")
    }

    // MARK: - Actions

    private func begin() {
        let sources = dex.map { ReviewSpeakView.sources($0) } ?? []
        let words = sources.compactMap { WordTones.make(headword: $0.headword, zhuyin: $0.zhuyin, pinyin: $0.pinyin) }
        var rng = SystemRandomNumberGenerator()
        questions = TonePairDrill.session(pair: (a, b), first: first, words: words, using: &rng)
        fading = ToneFading.applies(to: a, b) ? ToneFadingRecords.state(a, b) : ToneFading.State(step: 0)
        clips = [:]
        failed = questions.isEmpty
        index = 0
        chosen = nil
        right = 0
        finished = false
    }

    private func answer(_ q: TonePairDrill.Question, _ tone: Int) {
        guard chosen == nil else { return }
        chosen = tone
        // Only answers at the natural step say whether the pair is heard: a widened tone is easier, and so is the other
        // one by contrast.
        if (clips[q.id]?.step ?? 0) == 0 {
            stats.record(heard: [q.tone], chose: [tone])
            ListeningRecords.save(stats)
        }
        if ToneFading.applies(to: a, b) {
            fading.answered(right: tone == q.tone)
            ToneFadingRecords.save(fading, a, b)
        }
        if tone == q.tone {
            right += 1
            Haptics.correct()
        } else {
            Haptics.wrong()
        }
    }

    private func next() {
        player.stop()
        if index + 1 < questions.count {
            index += 1
            chosen = nil
        } else {
            finished = true
        }
    }

    /// Plays the question; one whose audio cannot be made (no network for the voice, a word that cannot be measured) is
    /// taken out of the session.
    private func play(_ q: TonePairDrill.Question) async {
        guard preview == nil else { return }
        if clips[q.id] == nil {
            loading = true
            let made = await load(q)
            loading = false
            guard questions.indices.contains(index), questions[index].id == q.id else { return }
            guard let made else {
                questions.remove(at: index)
                if questions.isEmpty { failed = true } else if index >= questions.count { finished = true }
                return
            }
            clips[q.id] = made
        }
        if let clip = clips[q.id] { player.play(data: clip.played) }
    }

    /// The two tones one after the other, the lower tone first whichever was played: the same order as the buttons.
    private func compare(_ q: TonePairDrill.Question) async {
        guard var clip = clips[q.id] else { return }
        if clip.other == nil, case .set(_, _, let other) = q.kind {
            // A fixed word's other tone is fetched when it is first asked for (the question itself plays sooner).
            if let data = await Self.audio(other, voice: q.voice) {
                clip.other = await Self.widened(data, tone: q.other, step: clip.step)?.data ?? data
            }
            clips[q.id] = clip
        }
        guard let other = clip.other else { return }
        player.play(q.tone == a ? [clip.played, other] : [other, clip.played], gap: 0.5)
    }

    /// A fixed word in the question's voice: 全字庫's recording when it is bundled, else the AI voice.
    private static func audio(_ c: ListeningDrill.Choice, voice: ListeningDrill.Voice) async -> Data? {
        if case .reference(let speaker) = voice, let url = ReferenceVoices.url(c, speaker: speaker),
           let data = try? Data(contentsOf: url) {
            return data
        }
        return await SoundService.shared.pronunciationAudio(for: c.text)
    }

    /// A one-syllable recording in `tone` with its melody widened at the strongest step from `step` down that the tone
    /// judge still hears as `tone` (`ToneFading.keeps`), and that step; nil at step 0, for the 1st and 4th tones, when no
    /// step is kept or when the recording cannot be measured (the natural recording is played then).
    private static func widened(_ data: Data, tone: Int, step: Int) async -> (data: Data, step: Int)? {
        guard step > 0, ToneFading.widens(tone) else { return nil }
        return await Task.detached(priority: .userInitiated) { () -> (data: Data, step: Int)? in
            guard let samples = AudioSamples.decode(data),
                  let take = ProsodyAnalyzer.analyze(samples, syllables: 1),
                  let range = ToneVariants.range(of: take) else { return nil }
            let kept = ToneFading.strongestKept(from: step) { s -> [Float]? in
                guard let made = ToneVariants.widened(samples, take: take, range: range, syllable: 0,
                                                       factor: ToneFading.factor(step: s, tone: tone)),
                      !made.isEmpty,
                      ToneFading.keeps(made, plain: samples, said: [tone], at: 0, range: range, judge: ToneJudge.shared)
                else { return nil }
                return made
            }
            return kept.map { (data: AudioSamples.wav($0.made), step: $0.step) }
        }.value
    }

    private func load(_ q: TonePairDrill.Question) async -> Clips? {
        let step = ToneFading.applies(to: a, b) ? fading.step : 0
        switch q.kind {
        case .set(_, let played, _):
            guard let data = await Self.audio(played, voice: q.voice) else { return nil }
            // A widening the judge does not keep steps down; when none is kept (or the recording cannot be measured)
            // the recording plays as it is.
            let made = await Self.widened(data, tone: q.tone, step: step)
            return Clips(played: made?.data ?? data, other: nil, step: step)
        case .own(let word, let k, let moved):
            guard let clip = await ModelVoice.load(word), let range = ToneVariants.range(of: clip.take) else { return nil }
            let said = moved ? q.other : q.tone
            let change = ToneVariants.Change(syllable: k, from: said, to: said == a ? b : a)
            let take = clip.take, samples = clip.samples
            // The tones the judge is asked to hear: the word as natives say it, and with syllable k moved.
            let surface = ToneSandhi.surface(word).map(\.said)
            guard surface.indices.contains(k) else { return nil }
            let naturalTones = surface.enumerated().map { $0.offset == k ? change.from : $0.element }
            let changedTones = surface.enumerated().map { $0.offset == k ? change.to : $0.element }
            let made = await Task.detached(priority: .userInitiated) { () -> (natural: [Float], changed: [Float])? in
                guard let plainChanged = ToneVariants.make(samples, take: take, range: range, change: change),
                      !plainChanged.isEmpty else { return nil }
                // The word as natives say it and with the syllable moved, each widened for the tone it then has, at the
                // strongest step the judge keeps both; else both plain.
                let kept = ToneFading.strongestKept(from: step) { s -> (natural: [Float], changed: [Float])? in
                    let naturalFactor = ToneFading.factor(step: s, tone: change.from)
                    let changedFactor = ToneFading.factor(step: s, tone: change.to)
                    guard let n = naturalFactor == 1 ? samples
                              : ToneVariants.widened(samples, take: take, range: range, syllable: k, factor: naturalFactor),
                          let c = changedFactor == 1 ? plainChanged
                              : ToneVariants.make(samples, take: take, range: range, change: change, widen: changedFactor),
                          !n.isEmpty, !c.isEmpty,
                          naturalFactor == 1 || ToneFading.keeps(n, plain: samples, said: naturalTones, at: k,
                                                                 range: range, judge: ToneJudge.shared),
                          changedFactor == 1 || ToneFading.keeps(c, plain: plainChanged, said: changedTones, at: k,
                                                                 range: range, judge: ToneJudge.shared)
                    else { return nil }
                    return (natural: n, changed: c)
                }
                return kept?.made ?? (natural: samples, changed: plainChanged)
            }.value
            guard let made else { return nil }
            let natural = AudioSamples.wav(made.natural), changed = AudioSamples.wav(made.changed)
            return moved ? Clips(played: changed, other: natural, step: step)
                         : Clips(played: natural, other: changed, step: step)
        }
    }
}

/// On the daily practice page: the pair of tones the learner does not hear apart yet (`TonePairDrill.pairsToTrain`),
/// with the way into its practice.
struct TonePairCard: View {
    let pair: (Int, Int)
    /// After the practice closes (the page reads the pair again: it may be heard now).
    var onDone: () -> Void = {}

    @State private var open = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label(L("聞き分けの練習"), systemImage: "ear.and.waveform")
                .scaledFont(size: 15, weight: .bold)
                .foregroundStyle(Theme.foreground)
            HStack(spacing: 14) {
                glyph(pair.0)
                Image(systemName: "arrow.left.arrow.right")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(Theme.muted)
                    .accessibilityHidden(true)
                glyph(pair.1)
                Spacer(minLength: 0)
            }
            Text(L("\(ToneLabel.name(pair.0))と\(ToneLabel.name(pair.1))を取り違えやすいようです。この2つだけを10問、聞き分けます（約1分）。"))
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
            .accessibilityIdentifier("tonePair.open")
        }
        .coachCard()
        .sheet(isPresented: $open, onDismiss: onDone) {
            TonePairDrillView(pair: pair)
        }
    }

    private func glyph(_ tone: Int) -> some View {
        VStack(spacing: 4) {
            ToneGlyph(tone: tone)
                .stroke(Theme.primaryInk, style: StrokeStyle(lineWidth: 3, lineCap: .round, lineJoin: .round))
                .frame(width: 40, height: 26)
                .accessibilityHidden(true)
            Text(ToneLabel.name(tone))
                .scaledFont(size: 12, weight: .bold)
                .foregroundStyle(Theme.foreground)
        }
    }
}
