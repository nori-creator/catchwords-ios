import SwiftUI

/// 「変調の練習」 (`ToneRuleDrill`): eight questions on one rule (3声＋3声, 一, 不). A word is shown with each
/// character's own tone, one character in blue; the learner says which tone that one is really said in. Nothing is
/// played before the answer (the voice would give it away). After it: the tones as natives say the word, the rule in
/// one line, the word in the model voice, and — where the tone changes — 「聞き比べる」: the same recording with the
/// syllable in its own tone, then as natives say it. The answers are kept per rule (`ToneRuleRecords`); whether the
/// rule is known is read from the latest of them (`ToneRuleDrill.knows`).
///
/// After a question on a 3rd tone, 一 or 不 that becomes a 2nd, the learner can say the word: the tone judge tells
/// whether the change was heard (`ToneRuleDrill.spoken`). It is a guide — nothing of it is kept or counted — and it shows only
/// once the learner's voice range has been measured.
///
/// Opened from the cause of a tone slip (`ToneHeardCard`) and from the daily practice page (`ToneRuleCard`).
struct ToneRuleDrillView: View {
    let rule: ToneRuleDrill.Rule
    /// The word the slip was in: the first question.
    var first: WordTones? = nil
    /// Fixed questions without sound, for the app's previews: the first is shown, answered with `chosen` when given.
    var preview: Fixed? = nil

    struct Fixed {
        var questions: [ToneRuleDrill.Question]
        var chosen: Int?
        /// The spoken step as it looks after a try.
        var spoken: ToneRuleDrill.Spoken? = nil
    }

    @Environment(\.dismiss) private var dismiss
    @Environment(DexStore.self) private var dex: DexStore?
    @State private var questions: [ToneRuleDrill.Question] = []
    @State private var index = 0
    @State private var chosen: Int?
    @State private var right = 0
    @State private var recent: [Bool] = []
    @State private var player = LabPlayer()
    @State private var clips: [String: Clips] = [:]
    @State private var finished = false
    @State private var recorder = VoiceRecorder()
    @State private var range: SpeakerRange? = LearnerVoiceRange.current
    @State private var spoken: ToneRuleDrill.Spoken?
    @State private var judging = false
    @State private var micProblem: String?

    /// A question's word in the model voice, and (when it could be made) the same recording with the asked syllable
    /// in the character's own tone.
    private struct Clips {
        var said: Data
        var own: Data?
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if finished {
                        summary
                    } else if questions.indices.contains(index) {
                        question(questions[index])
                    } else {
                        ProgressView().frame(maxWidth: .infinity, minHeight: 120)
                    }
                }
                .padding(16)
            }
            // The preview of the spoken step opens at the bottom, where the step is.
            .defaultScrollAnchor(preview?.spoken != nil ? .bottom : .top)
            .background(Theme.background.ignoresSafeArea())
            .navigationTitle(L("変調の練習"))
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
            guard questions.isEmpty else { return }
            if let preview {
                questions = preview.questions
                chosen = preview.chosen
                spoken = preview.spoken
            } else {
                begin()
            }
        }
    }

    // MARK: - One question

    private func question(_ q: ToneRuleDrill.Question) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Text(verbatim: "\(index + 1) / \(questions.count)")
                    .scaledFont(size: 14, weight: .bold, monospacedDigit: true)
                    .foregroundStyle(Theme.muted)
                Spacer()
                Text(ToneRuleText.name(rule))
                    .scaledFont(size: 13, weight: .semibold)
                    .foregroundStyle(Theme.muted)
            }
            ProgressView(value: Double(index), total: Double(max(1, questions.count)))
                .tint(Theme.primary)
            VStack(spacing: 10) {
                wordView(q)
                Text(chosen == nil ? L("それぞれの字の声調") : L("この語での言い方"))
                    .scaledFont(size: 12, weight: .semibold)
                    .foregroundStyle(Theme.muted)
                Text(L("この語の中で、青い字は何声で言いますか？"))
                    .scaledFont(size: 15, weight: .bold)
                    .foregroundStyle(Theme.foreground)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 4)
            }
            .frame(maxWidth: .infinity)
            HStack(spacing: 10) {
                ForEach(rule.choices, id: \.self) { tone in
                    choiceButton(q, tone: tone)
                }
            }
            if let chosen {
                feedback(q, chosen)
            }
        }
        .task(id: q.id) { await prepare(q) }
    }

    /// The word, the asked character in the app's blue. Under each character its own tone before the answer, and the
    /// tone natives say in this word after it (a changed one in blue).
    private func wordView(_ q: ToneRuleDrill.Question) -> some View {
        let said = ToneSandhi.surface(q.word)
        return HStack(alignment: .top, spacing: 14) {
            ForEach(Array(q.word.syllables.enumerated()), id: \.offset) { i, syllable in
                let own = ToneRuleDrill.ownTone(q.word, i)
                let now = chosen == nil ? own : (i == q.ask.syllable ? q.ask.said : (said[safe: i]?.said ?? own))
                let moved = chosen != nil && now != own
                VStack(spacing: 6) {
                    Text(verbatim: syllable.char)
                        .scaledFont(size: 40, weight: .heavy)
                        .foregroundStyle(i == q.ask.syllable ? Theme.primary : Theme.foreground)
                    ToneGlyph(tone: now)
                        .stroke(moved ? Theme.primary : Theme.muted,
                                style: StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round))
                        .frame(width: 32, height: 20)
                        .accessibilityHidden(true)
                    Text(ToneLabel.name(now))
                        .scaledFont(size: 12, weight: moved ? .bold : .semibold)
                        .foregroundStyle(moved ? Theme.primaryInk : Theme.muted)
                }
            }
        }
        .accessibilityElement(children: .combine)
    }

    private func choiceButton(_ q: ToneRuleDrill.Question, tone: Int) -> some View {
        let answered = chosen != nil
        let isAnswer = tone == q.ask.said
        let isChosen = tone == chosen
        let tint: Color = !answered ? Theme.primaryInk : isAnswer ? Theme.ok : isChosen ? Theme.destructive : Theme.muted
        let edge: Color = !answered ? Theme.border : isAnswer ? Theme.ok : isChosen ? Theme.destructive : Theme.border
        return Button {
            answer(q, tone)
        } label: {
            VStack(spacing: 6) {
                ToneGlyph(tone: tone)
                    .stroke(tint, style: StrokeStyle(lineWidth: 3, lineCap: .round, lineJoin: .round))
                    .frame(width: 40, height: 26)
                    .accessibilityHidden(true)
                Text(ToneLabel.name(tone))
                    .scaledFont(size: 14, weight: .bold)
                    .foregroundStyle(tint)
            }
            .frame(maxWidth: .infinity, minHeight: 84)
            .padding(.vertical, 6)
            .background(Theme.card, in: .rect(cornerRadius: 18, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous)
                .stroke(edge, lineWidth: answered && (isAnswer || isChosen) ? 3 : 1))
        }
        .buttonStyle(PressableStyle())
        .disabled(answered)
        .accessibilityIdentifier("toneRule.choice.\(tone)")
    }

    private func feedback(_ q: ToneRuleDrill.Question, _ chosen: Int) -> some View {
        let ok = chosen == q.ask.said
        let clip = clips[q.id]
        return VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: ok ? "checkmark.circle.fill" : "xmark.circle.fill")
                    .foregroundStyle(ok ? Theme.ok : Theme.destructive)
                Text(ok ? L("正解！") : L("\(ToneLabel.name(q.ask.said))で言います"))
                    .scaledFont(size: 15, weight: .bold)
                    .foregroundStyle(Theme.foreground)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Text(ToneRuleText.reason(q.ask.reason)) // lang-ok: the app's own text (L), not the server's
                .scaledFont(size: 14)
                .foregroundStyle(Theme.foreground)
                .fixedSize(horizontal: false, vertical: true)
            if clip != nil {
                HStack(spacing: 10) {
                    Button {
                        if let clip { player.play(data: clip.said) }
                    } label: {
                        Label(L("もう一度聞く"), systemImage: "speaker.wave.2.fill")
                            .scaledFont(size: 14, weight: .bold)
                            .foregroundStyle(Theme.primaryInk)
                            .frame(maxWidth: .infinity, minHeight: 48)
                            .background(Theme.primary.opacity(0.12), in: Capsule())
                    }
                    .buttonStyle(PressableStyle())
                    .accessibilityIdentifier("toneRule.play")
                    if let own = clip?.own, let said = clip?.said {
                        Button {
                            player.play([own, said], gap: 0.5)
                        } label: {
                            Label(L("聞き比べる"), systemImage: "play.circle.fill")
                                .scaledFont(size: 14, weight: .bold)
                                .foregroundStyle(Theme.primaryInk)
                                .frame(maxWidth: .infinity, minHeight: 48)
                                .background(Theme.primary.opacity(0.12), in: Capsule())
                        }
                        .buttonStyle(PressableStyle())
                        .accessibilityIdentifier("toneRule.compare")
                    }
                }
                if clip?.own != nil {
                    Text(L("聞き比べ：字の声調のまま言った音 → 実際の言い方"))
                        .scaledFont(size: 12)
                        .foregroundStyle(Theme.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            speakStep(q)
            Button(action: next) {
                Text(index + 1 < questions.count ? L("次へ") : L("結果を見る"))
                    .scaledFont(size: 15, weight: .bold)
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity, minHeight: 48)
                    .background(Theme.primary, in: Capsule())
            }
            .buttonStyle(PressableStyle())
            .accessibilityIdentifier("toneRule.next")
        }
        .coachCard()
    }

    // MARK: - Saying it

    /// The spoken step shows where the judge can tell the change (`ToneRuleDrill.canSpeak`) and the learner's voice
    /// range is known (the previews show it as it looks after a try).
    private func speaks(_ q: ToneRuleDrill.Question) -> Bool {
        guard ToneRuleDrill.canSpeak(q) else { return false }
        if let preview { return preview.spoken != nil }
        return range != nil && ToneJudge.shared != nil
    }

    @ViewBuilder
    private func speakStep(_ q: ToneRuleDrill.Question) -> some View {
        if speaks(q) {
            VStack(alignment: .leading, spacing: 10) {
                Text(L("声に出して確かめる"))
                    .scaledFont(size: 13, weight: .bold)
                    .foregroundStyle(Theme.muted)
                HStack(alignment: .center, spacing: 12) {
                    Button {
                        toggleMic(q)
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
                    .disabled(judging || preview != nil)
                    .accessibilityLabel(recorder.phase == .recording ? L("止める") : L("話す"))
                    .accessibilityIdentifier("toneRule.mic")
                    spokenLine(q)
                }
                Text(L("声での確認は目安です。正解・不正解には数えません。"))
                    .scaledFont(size: 12)
                    .foregroundStyle(Theme.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.secondary.opacity(0.6), in: .rect(cornerRadius: 14, style: .continuous))
        }
    }

    /// Beside the microphone: what to do, or what the last try sounded like.
    private func spokenLine(_ q: ToneRuleDrill.Question) -> some View {
        let own = ToneRuleDrill.ownTone(q.word, q.ask.syllable)
        let text: String
        let tint: Color
        if let micProblem {
            text = micProblem
            tint = Theme.destructive
        } else {
            switch spoken {
            case nil:
                text = L("マイクを押して、この語を言ってみましょう")
                tint = Theme.muted
            case .made?:
                text = L("変えて言えていました。\(ToneLabel.name(q.ask.said))に聞こえました。")
                tint = Theme.ok
            case .notMade?:
                text = L("\(ToneLabel.name(own))のまま聞こえました。青い字を\(ToneLabel.name(q.ask.said))で言ってみましょう。")
                tint = Theme.foreground
            case .unclear?:
                text = L("はっきり聞き取れませんでした。もう一度言ってみましょう。")
                tint = Theme.foreground
            }
        }
        return Text(text)
            .scaledFont(size: 14, weight: spoken == nil && micProblem == nil ? .regular : .semibold)
            .foregroundStyle(tint)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityIdentifier("toneRule.spoken")
    }

    private func toggleMic(_ q: ToneRuleDrill.Question) {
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
                try recorder.start { samples in hear(samples, q) }
            } catch {
                micProblem = L("うまく聞き取れませんでした。静かな所で、少し大きな声ではっきり言ってみてください。")
            }
        }
    }

    /// Measures the try on the phone (nothing is kept or sent) and reads the asked syllable with the tone judge.
    private func hear(_ samples: [Float], _ q: ToneRuleDrill.Question) {
        guard let range, let judge = ToneJudge.shared else { return }
        let word = q.word
        let count = word.syllables.count
        judging = true
        Task {
            let measured = await Task.detached(priority: .userInitiated) {
                ProsodyAnalyzer.analyzeWithTrace(samples, syllables: count)
            }.value
            judging = false
            if let measured { LearnerVoiceRange.heard(measured.take) }
            guard questions.indices.contains(index), questions[index].id == q.id else { return }
            let judged = measured.map { judge.judge(NormalizedSyllable.make($0.take, range: range), word: word) } ?? []
            guard q.ask.syllable < judged.count else {
                micProblem = L("うまく聞き取れませんでした。静かな所で、少し大きな声ではっきり言ってみてください。")
                Haptics.warning()
                return
            }
            let result = ToneRuleDrill.spoken(judged[q.ask.syllable], ask: q.ask,
                                              own: ToneRuleDrill.ownTone(word, q.ask.syllable), rule: q.rule)
            withAnimation(.easeOut(duration: 0.2)) { spoken = result }
            switch result {
            case .made: Haptics.correct()
            case .notMade: Haptics.wrong()
            case .unclear: Haptics.warning()
            }
        }
    }

    // MARK: - Summary

    private var summary: some View {
        let known = ToneRuleDrill.knows(recent) == true
        return VStack(alignment: .leading, spacing: 14) {
            Text(L("\(right) / \(questions.count) 問正解"))
                .scaledFont(size: 28, weight: .heavy, monospacedDigit: true)
                .foregroundStyle(Theme.foreground)
            Label(known ? L("このルールは身に付いています。声に出して言う時にも、同じように変えましょう。")
                        : L("まだ迷う所があります。時間を空けてもう一度やると、身に付きます。"),
                  systemImage: known ? "checkmark.seal.fill" : "arrow.triangle.2.circlepath")
                .scaledFont(size: 14, weight: .semibold)
                .foregroundStyle(known ? Theme.ok : Theme.foreground)
                .fixedSize(horizontal: false, vertical: true)
            VStack(alignment: .leading, spacing: 8) {
                Text(ToneRuleText.name(rule))
                    .scaledFont(size: 13, weight: .bold)
                    .foregroundStyle(Theme.muted)
                ForEach(ToneRuleText.recap(rule), id: \.self) { line in
                    HStack(alignment: .top, spacing: 8) {
                        Circle().fill(Theme.primary).frame(width: 6, height: 6)
                            .padding(.top, 7)
                            .accessibilityHidden(true)
                        Text(line)
                            .scaledFont(size: 14)
                            .foregroundStyle(Theme.foreground)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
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
            .accessibilityIdentifier("toneRule.again")
        }
        .coachCard()
        .accessibilityIdentifier("toneRule.summary")
    }

    // MARK: - Actions

    private func begin() {
        let sources = dex.map { ReviewSpeakView.sources($0) } ?? []
        let words = sources.compactMap { WordTones.make(headword: $0.headword, zhuyin: $0.zhuyin, pinyin: $0.pinyin) }
        var rng = SystemRandomNumberGenerator()
        questions = ToneRuleDrill.session(rule: rule, first: first, words: words, using: &rng)
        recent = ToneRuleRecords.all[rule] ?? []
        index = 0
        chosen = nil
        right = 0
        finished = questions.isEmpty
        clearSpoken()
    }

    private func answer(_ q: ToneRuleDrill.Question, _ tone: Int) {
        guard chosen == nil else { return }
        withAnimation(.easeOut(duration: 0.2)) { chosen = tone }
        let ok = tone == q.ask.said
        if preview == nil {
            ToneRuleRecords.add(ok, rule: rule)
            recent = ToneRuleDrill.adding(ok, to: recent)
        }
        if ok {
            right += 1
            Haptics.correct()
        } else {
            Haptics.wrong()
        }
        if let clip = clips[q.id] { player.play(data: clip.said) }
    }

    private func clearSpoken() {
        recorder.cancel()
        spoken = nil
        micProblem = nil
        judging = false
    }

    private func next() {
        player.stop()
        clearSpoken()
        if index + 1 < questions.count {
            index += 1
            chosen = nil
        } else {
            finished = true
        }
    }

    /// Gets the question's voice ready while the learner reads it; it plays when they answer (or when it arrives,
    /// if they answered first). Without a voice (no network) the question still works: the answer and the rule show.
    private func prepare(_ q: ToneRuleDrill.Question) async {
        guard preview == nil, clips[q.id] == nil else { return }
        guard let made = await load(q) else { return }
        clips[q.id] = made
        if questions.indices.contains(index), questions[index].id == q.id, chosen != nil {
            player.play(data: made.said)
        }
    }

    private func load(_ q: ToneRuleDrill.Question) async -> Clips? {
        if let clip = await ModelVoice.load(q.word) {
            let said = AudioSamples.wav(clip.samples)
            let own = ToneRuleDrill.ownTone(q.word, q.ask.syllable)
            guard q.ask.changes, (1...4).contains(own), let range = ToneVariants.range(of: clip.take) else {
                return Clips(said: said, own: nil)
            }
            let change = ToneVariants.Change(syllable: q.ask.syllable, from: q.ask.said, to: own)
            let take = clip.take, samples = clip.samples
            let made = await Task.detached(priority: .userInitiated) {
                ToneVariants.make(samples, take: take, range: range, change: change)
            }.value
            return Clips(said: said, own: made.flatMap { $0.isEmpty ? nil : AudioSamples.wav($0) })
        }
        guard let data = await SoundService.shared.pronunciationAudio(for: q.word.headword) else { return nil }
        return Clips(said: data, own: nil)
    }
}

/// The rule practice's words: each rule's name, the one line under an answer, and the rule in full for the end.
enum ToneRuleText {
    private static var yi: String { String(ToneSandhi.yi) }
    private static var bu: String { String(ToneSandhi.bu) }

    static func name(_ rule: ToneRuleDrill.Rule) -> String {
        switch rule {
        case .third: L("第3声＋第3声")
        case .yi: L("「\(yi)」の変調")
        case .bu: L("「\(bu)」の変調")
        }
    }

    static func reason(_ reason: ToneRuleDrill.Reason) -> String {
        switch reason {
        case .thirdBeforeThird: L("第3声が続く時、前の第3声は第2声で言います。")
        case .thirdLast: L("第3声が続く時、最後の1つは第3声のままです。")
        case .thirdBeforeOther: L("後ろが第3声でなければ、第3声のまま低く言います。")
        case .yiBeforeFourth: L("「\(yi)」は、第4声の前では第2声で言います。")
        case .yiBeforeOther: L("「\(yi)」は、第1声・第2声・第3声の前では第4声で言います。")
        case .yiKeeps: L("「\(yi)」は、語の最後・順番や数・日付では第1声のままです。")
        case .buBeforeFourth: L("「\(bu)」は、第4声の前では第2声で言います。")
        case .buKeeps: L("「\(bu)」は、第4声の前でなければ第4声のままです。")
        }
    }

    static func recap(_ rule: ToneRuleDrill.Rule) -> [String] {
        switch rule {
        case .third: [reason(.thirdBeforeThird), reason(.thirdLast), reason(.thirdBeforeOther)]
        case .yi: [reason(.yiBeforeFourth), reason(.yiBeforeOther), reason(.yiKeeps)]
        case .bu: [reason(.buBeforeFourth), reason(.buKeeps)]
        }
    }
}

/// On the daily practice page: the rule a tone slip was put down to and that the latest answers do not show as known
/// (`ToneRuleDrill.rulesToTrain`), with the way into its practice.
struct ToneRuleCard: View {
    let rule: ToneRuleDrill.Rule
    /// After the practice closes (the page reads the rules again: this one may be known now).
    var onDone: () -> Void = {}

    @State private var open = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label(L("変調の練習"), systemImage: "arrow.triangle.swap")
                .scaledFont(size: 15, weight: .bold)
                .foregroundStyle(Theme.foreground)
            Text(ToneRuleText.name(rule))
                .scaledFont(size: 20, weight: .heavy)
                .foregroundStyle(Theme.primaryInk)
            Text(L("字の声調のまま言っていた所がありました。どの字が、何声に変わるかを8問で確かめます（約1分）。"))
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
            .accessibilityIdentifier("toneRule.open")
        }
        .coachCard()
        .sheet(isPresented: $open, onDismiss: onDone) {
            ToneRuleDrillView(rule: rule)
        }
    }
}
