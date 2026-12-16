import SwiftUI

/// A tone's melody as a small line: levels 1–5 through the syllable, in the forms Taiwan says them
/// (`ToneVariants.templates` — the 3rd low and falling, without the textbook rise).
struct ToneGlyph: Shape {
    let tone: Int

    func path(in rect: CGRect) -> Path {
        let levels = ToneVariants.templates[tone] ?? [3, 3]
        var p = Path()
        for (i, level) in levels.enumerated() {
            let x = rect.minX + rect.width * CGFloat(i) / CGFloat(max(levels.count - 1, 1))
            let y = rect.maxY - rect.height * CGFloat((level - 1) / 4)
            if i == 0 { p.move(to: CGPoint(x: x, y: y)) } else { p.addLine(to: CGPoint(x: x, y: y)) }
        }
        return p
    }
}

/// 「台湾の人には、こう聞こえました」 and why (`ToneTriage`): the syllable as natives say it beside the tone the try
/// sounded like — both playable in the same model voice, so only the tone differs — and the cause of the slip. The
/// cause comes from the learner's records when they say one; otherwise two quick checks find it (about 15 seconds):
/// which tone the syllable has, then, twice, which of two versions is in that tone. Each cause has its own next step;
/// for a pair that is not heard, the way into its listening practice (`TonePairDrillView`); for a change not made, the
/// way into the rule's practice (`ToneRuleDrillView`).
///
/// Shown in the detailed result (`SpeakFeedbackView`) when the pass line stopped the try on one syllable's tone.
struct ToneHeardCard: View {
    let slip: ToneSlip
    let word: WordTones
    let player: LabPlayer
    /// A finding to show at once (the app's previews).
    var preset: ToneTriage.Finding? = nil

    private enum Stage: Equatable {
        case card
        case tone
        case hear(Int)
        case found
    }

    @State private var stage: Stage = .card
    @State private var right: [Float] = []
    @State private var changed: [Float] = []
    @State private var loading = true
    @State private var finding: ToneTriage.Finding?
    @State private var pickedTone: Int?
    @State private var rightIsA = Bool.random()
    @State private var answers: [Bool] = []
    /// 「聞き分けの練習」 on this slip's two tones (`TonePairDrillView`).
    @State private var pairOpen = false
    /// 「変調の練習」 on this slip's rule (`ToneRuleDrillView`).
    @State private var ruleOpen = false
    /// 「声の動かし方の練習」 on this slip's pair of tones (`ToneSayDrillView`).
    @State private var sayOpen = false

    private var char: String { word.syllables[safe: slip.syllable]?.char ?? "" }
    private var pinyin: String { word.syllables[safe: slip.syllable]?.pinyin ?? "" }
    private var canCompare: Bool { !right.isEmpty && !changed.isEmpty }
    private var heardRight: Int { answers.filter { $0 }.count }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Label(L("台湾の人には、こう聞こえました"), systemImage: "ear")
                .scaledFont(size: 15, weight: .bold)
                .foregroundStyle(Theme.foreground)
            heardRow
            if slip.isChanged {
                Text(L("辞書は\(ToneLabel.name(slip.written))ですが、この語では\(ToneLabel.name(slip.wanted))で言います。"))
                    .scaledFont(size: 12)
                    .foregroundStyle(Theme.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Divider()
            switch stage {
            case .card: cardStage
            case .tone: toneStage
            case .hear(let n): hearStage(n)
            case .found: foundStage
            }
        }
        .coachCard()
        .accessibilityIdentifier("toneCause.card")
        .task { await prepare() }
        .sheet(isPresented: $pairOpen) {
            TonePairDrillView(pair: (slip.wanted, slip.heard), first: word)
        }
        .sheet(isPresented: $ruleOpen) {
            if let rule = ToneRuleDrill.rule(of: slip) {
                ToneRuleDrillView(rule: rule, first: word)
            }
        }
        .sheet(isPresented: $sayOpen) {
            if let target = ToneSayDrill.target(slip, word: word) {
                ToneSayDrillView(target: target, first: (word: word, syllable: slip.syllable))
            }
        }
    }

    // MARK: - Wanted and heard, side by side

    private var heardRow: some View {
        HStack(alignment: .top, spacing: 10) {
            side(title: L("手本"), tone: slip.wanted, tint: Theme.primary, samples: right, id: "toneCause.play.model")
            Image(systemName: "arrow.right")
                .font(.system(size: 15, weight: .bold))
                .foregroundStyle(Theme.muted)
                .padding(.top, 44)
                .accessibilityHidden(true)
            side(title: L("聞こえた言い方"), tone: slip.heard, tint: Theme.destructive, samples: changed, id: "toneCause.play.heard")
        }
    }

    private func side(title: String, tone: Int, tint: Color, samples: [Float], id: String) -> some View {
        VStack(spacing: 6) {
            Text(title)
                .scaledFont(size: 11, weight: .bold)
                .foregroundStyle(Theme.muted)
            Text(verbatim: char)
                .scaledFont(size: 30, weight: .heavy)
                .foregroundStyle(Theme.foreground)
            Text(verbatim: PinyinTone.retone(pinyin, to: tone))
                .scaledFont(size: 17, weight: .bold)
                .foregroundStyle(tint)
            ToneGlyph(tone: tone)
                .stroke(tint, style: StrokeStyle(lineWidth: 3, lineCap: .round, lineJoin: .round))
                .frame(width: 44, height: 28)
                .accessibilityHidden(true)
            Text(ToneLabel.name(tone))
                .scaledFont(size: 12, weight: .semibold)
                .foregroundStyle(Theme.foreground)
            Button {
                player.play(samples: samples)
            } label: {
                Image(systemName: "speaker.wave.2.fill")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(tint)
                    .frame(width: 44, height: 44)
                    .background(tint.opacity(0.12), in: Circle())
            }
            .buttonStyle(PressableStyle(scale: 0.92))
            .disabled(samples.isEmpty)
            .opacity(samples.isEmpty ? (loading ? 0.4 : 0) : 1)
            .accessibilityLabel(L("\(title)を聞く"))
            .accessibilityIdentifier(id)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 10)
        .background(tint.opacity(0.06), in: .rect(cornerRadius: 16, style: .continuous))
    }

    // MARK: - Before the check

    @ViewBuilder
    private var cardStage: some View {
        if let finding {
            causeBlock(finding)
        } else {
            Text(L("同じ間違いでも、原因は人によって違います。原因が分かると、練習が近道になります。"))
                .scaledFont(size: 13)
                .foregroundStyle(Theme.muted)
                .fixedSize(horizontal: false, vertical: true)
            startButton(L("原因を調べる（約15秒）"))
        }
    }

    private func startButton(_ title: String) -> some View {
        Button {
            player.stop()
            pickedTone = nil
            answers = []
            stage = .tone
        } label: {
            Label(title, systemImage: "stethoscope")
                .scaledFont(size: 15, weight: .bold)
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity, minHeight: 48)
                .background(Theme.primary, in: Capsule())
        }
        .buttonStyle(PressableStyle())
        .accessibilityIdentifier("toneCause.start")
    }

    // MARK: - Check 1: which tone is it?

    private var toneStage: some View {
        VStack(alignment: .leading, spacing: 10) {
            stepLine(1)
            Text(L("「\(char)」は、辞書では何声？"))
                .scaledFont(size: 16, weight: .heavy)
                .foregroundStyle(Theme.foreground)
            HStack(spacing: 8) {
                ForEach(1...4, id: \.self) { tone in
                    toneChoice(tone)
                }
            }
            if let pickedTone {
                let ok = pickedTone == slip.written
                Text(ok ? L("正解。\(ToneLabel.name(slip.written))です") : L("辞書の声調は\(ToneLabel.name(slip.written))です"))
                    .scaledFont(size: 14, weight: .bold)
                    .foregroundStyle(ok ? Theme.ok : Theme.destructive)
            }
        }
    }

    private func toneChoice(_ tone: Int) -> some View {
        let answered = pickedTone != nil
        let isRight = answered && tone == slip.written
        let isWrongPick = answered && tone == pickedTone && tone != slip.written
        let tint: Color = isRight ? Theme.ok : (isWrongPick ? Theme.destructive : Theme.primaryInk)
        return Button {
            pick(tone)
        } label: {
            VStack(spacing: 6) {
                ToneGlyph(tone: tone)
                    .stroke(tint, style: StrokeStyle(lineWidth: 3, lineCap: .round, lineJoin: .round))
                    .frame(width: 34, height: 24)
                Text(ToneLabel.name(tone))
                    .scaledFont(size: 12, weight: .bold)
                    .foregroundStyle(tint)
            }
            .frame(maxWidth: .infinity, minHeight: 72)
            .background(tint.opacity(isRight || isWrongPick ? 0.16 : 0.08), in: .rect(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(PressableStyle())
        .disabled(answered)
        .accessibilityIdentifier("toneCause.tone.\(tone)")
    }

    private func pick(_ tone: Int) {
        guard pickedTone == nil else { return }
        pickedTone = tone
        if tone == slip.written { Haptics.success() } else { Haptics.warning() }
        Task {
            try? await Task.sleep(for: .seconds(1.1))
            guard stage == .tone else { return }
            if canCompare { startHearing(0) } else { finish() }
        }
    }

    // MARK: - Check 2: which one is in that tone?

    private func hearStage(_ n: Int) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            stepLine(2)
            Text(L("\(ToneLabel.name(slip.wanted))で言っているのは、どっち？"))
                .scaledFont(size: 16, weight: .heavy)
                .foregroundStyle(Theme.foreground)
            Text(verbatim: "\(n + 1) / \(ToneTriage.hearingTrials)")
                .scaledFont(size: 12, weight: .bold, monospacedDigit: true)
                .foregroundStyle(Theme.muted)
            HStack(spacing: 12) {
                hearOption(isA: true)
                hearOption(isA: false)
            }
        }
    }

    private func hearOption(isA: Bool) -> some View {
        let samples = isA == rightIsA ? right : changed
        return VStack(spacing: 8) {
            Button {
                player.play(samples: samples)
            } label: {
                VStack(spacing: 4) {
                    Image(systemName: "speaker.wave.2.fill")
                        .font(.system(size: 20, weight: .semibold))
                    Text(verbatim: isA ? "A" : "B")
                        .scaledFont(size: 17, weight: .heavy)
                }
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity, minHeight: 72)
                .background(Theme.primary, in: .rect(cornerRadius: 16, style: .continuous))
            }
            .buttonStyle(PressableStyle(scale: 0.95))
            .accessibilityLabel(isA ? L("A を聞く") : L("B を聞く"))
            Button {
                choose(isA)
            } label: {
                Text(isA ? L("A を選ぶ") : L("B を選ぶ"))
                    .scaledFont(size: 14, weight: .bold)
                    .foregroundStyle(Theme.primaryInk)
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .background(Theme.primary.opacity(0.12), in: Capsule())
            }
            .buttonStyle(PressableStyle())
            .accessibilityIdentifier(isA ? "toneCause.choose.a" : "toneCause.choose.b")
        }
    }

    private func startHearing(_ n: Int) {
        rightIsA = Bool.random()
        stage = .hear(n)
        player.play([AudioSamples.wav(rightIsA ? right : changed), AudioSamples.wav(rightIsA ? changed : right)], gap: 0.6)
    }

    /// No right or wrong between the two rounds: the second must be heard, not remembered from the first.
    private func choose(_ isA: Bool) {
        guard case .hear(let n) = stage else { return }
        player.stop()
        let ok = isA == rightIsA
        answers.append(ok)
        var stats = ListeningRecords.current
        stats.record(heard: [slip.wanted], chose: [ok ? slip.wanted : slip.heard])
        ListeningRecords.save(stats)
        Haptics.selection()
        if n + 1 < ToneTriage.hearingTrials { startHearing(n + 1) } else { finish() }
    }

    private func finish() {
        let knew = pickedTone == slip.written
        let (cause, also) = ToneTriage.decide(slip, knewTone: knew, heard: answers)
        let found = ToneTriage.Finding(slip: slip, cause: cause, also: also, asked: true, at: Date())
        ToneTriageRecords.add(found)
        if !knew { ToneMemoryRecords.answer(slip.headword, right: false) }
        finding = found
        stage = .found
        Haptics.success()
    }

    // MARK: - The cause

    @ViewBuilder
    private var foundStage: some View {
        if let finding {
            causeBlock(finding)
            if finding.asked, pickedTone != nil {
                HStack(spacing: 14) {
                    checkMark(L("声調を知っている"), ok: pickedTone == slip.written)
                    if !answers.isEmpty {
                        checkMark(L("聞き分け \(heardRight) / \(answers.count)"), ok: heardRight == answers.count)
                    }
                }
            }
        }
    }

    private func checkMark(_ text: String, ok: Bool) -> some View {
        Label(text, systemImage: ok ? "checkmark.circle.fill" : "xmark.circle.fill")
            .scaledFont(size: 12, weight: .semibold)
            .foregroundStyle(ok ? Theme.ok : Theme.destructive)
    }

    private func causeBlock(_ f: ToneTriage.Finding) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: Self.icon(f.cause))
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: 30, height: 30)
                    .background(Theme.primary, in: Circle())
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 1) {
                    Text(f.asked ? L("原因") : L("原因（これまでの記録から）"))
                        .scaledFont(size: 11, weight: .bold)
                        .foregroundStyle(Theme.muted)
                    Text(Self.title(f.cause))
                        .scaledFont(size: 16, weight: .heavy)
                        .foregroundStyle(Theme.foreground)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Text(detail(f.cause))
                .scaledFont(size: 13)
                .foregroundStyle(Theme.foreground)
                .fixedSize(horizontal: false, vertical: true)
            VStack(alignment: .leading, spacing: 4) {
                Text(L("次にやること"))
                    .scaledFont(size: 11, weight: .bold)
                    .foregroundStyle(Theme.primaryInk)
                Text(nextStep(f.cause))
                    .scaledFont(size: 14, weight: .bold)
                    .foregroundStyle(Theme.foreground)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.primary.opacity(0.08), in: .rect(cornerRadius: 14, style: .continuous))
            if let also = f.also {
                Text(L("もう1つ: \(Self.title(also))"))
                    .scaledFont(size: 12, weight: .semibold)
                    .foregroundStyle(Theme.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if f.cause == .hearing || f.also == .hearing {
                Button {
                    player.stop()
                    pairOpen = true
                } label: {
                    Label(L("この2つを聞き分ける練習（約1分）"), systemImage: "ear.and.waveform")
                        .scaledFont(size: 15, weight: .bold)
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity, minHeight: 48)
                        .background(Theme.primary, in: Capsule())
                }
                .buttonStyle(PressableStyle())
                .accessibilityIdentifier("toneCause.pair")
            }
            if f.cause == .rule || f.also == .rule, ToneRuleDrill.rule(of: slip) != nil {
                Button {
                    player.stop()
                    ruleOpen = true
                } label: {
                    Label(L("変調の練習（約1分）"), systemImage: "arrow.triangle.swap")
                        .scaledFont(size: 15, weight: .bold)
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity, minHeight: 48)
                        .background(Theme.primary, in: Capsule())
                }
                .buttonStyle(PressableStyle())
                .accessibilityIdentifier("toneCause.rule")
            }
            if f.cause == .saying || f.also == .saying, ToneSayDrill.target(slip, word: word) != nil {
                Button {
                    player.stop()
                    sayOpen = true
                } label: {
                    Label(L("声の動かし方の練習（約1分）"), systemImage: "waveform")
                        .scaledFont(size: 15, weight: .bold)
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity, minHeight: 48)
                        .background(Theme.primary, in: Capsule())
                }
                .buttonStyle(PressableStyle())
                .accessibilityIdentifier("toneCause.say")
            }
            HStack(spacing: 10) {
                if canCompare {
                    Button {
                        player.play([AudioSamples.wav(right), AudioSamples.wav(changed)], gap: 0.5)
                    } label: {
                        Label(L("聞き比べる"), systemImage: "play.circle.fill")
                            .scaledFont(size: 14, weight: .bold)
                            .foregroundStyle(Theme.primaryInk)
                            .frame(maxWidth: .infinity, minHeight: 44)
                            .background(Theme.primary.opacity(0.12), in: Capsule())
                    }
                    .buttonStyle(PressableStyle())
                }
                if !f.asked {
                    Button {
                        player.stop()
                        pickedTone = nil
                        answers = []
                        stage = .tone
                    } label: {
                        Label(L("調べ直す"), systemImage: "stethoscope")
                            .scaledFont(size: 14, weight: .bold)
                            .foregroundStyle(Theme.primaryInk)
                            .frame(maxWidth: .infinity, minHeight: 44)
                            .background(Theme.primary.opacity(0.12), in: Capsule())
                    }
                    .buttonStyle(PressableStyle())
                    .accessibilityIdentifier("toneCause.again")
                }
            }
        }
        .accessibilityIdentifier("toneCause.found")
    }

    private func stepLine(_ n: Int) -> some View {
        Text(verbatim: "\(n) / 2")
            .scaledFont(size: 11, weight: .heavy, monospacedDigit: true)
            .foregroundStyle(.white)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(Theme.primary, in: Capsule())
    }

    // MARK: - The words

    static func icon(_ cause: ToneCause) -> String {
        switch cause {
        case .memory: "brain.head.profile"
        case .rule: "arrow.triangle.swap"
        case .hearing: "ear"
        case .saying: "mouth"
        }
    }

    static func title(_ cause: ToneCause) -> String {
        switch cause {
        case .memory: L("声調の覚え違い")
        case .rule: L("声調が変わるルール")
        case .hearing: L("2つの声調の聞き分け")
        case .saying: L("声の動かし方")
        }
    }

    private func detail(_ cause: ToneCause) -> String {
        let label = word.label(slip.syllable)
        switch cause {
        case .memory:
            return L("「\(label)」は\(ToneLabel.name(slip.written))です。言い方より先に、この語の声調を覚え直すのが近道です。")
        case .rule:
            switch ToneSandhi.surface(word)[safe: slip.syllable]?.change {
            case .yi?:
                return L("「\(char)」は後ろの音節で声調が変わります。この語では\(ToneLabel.name(slip.wanted))で言います。")
            case .bu?:
                return L("「\(char)」は第4声の前で第2声に変わります。辞書の声調のままだと、別の声調に聞こえます。")
            default:
                return L("第3声が続く時、前の第3声は第2声で言います。辞書は第3声のままなので、気づきにくい所です。")
            }
        case .hearing:
            return L("\(ToneLabel.name(slip.wanted))と\(ToneLabel.name(slip.heard))の違いが、まだ耳で区別しにくいようです。聞き分けられるようになると、言い方も良くなります。")
        case .saying:
            return L("声調は覚えていて、聞き分けもできています。あとは声の動かし方です。手本のすぐ後にまねて言い、どう聞こえたかを確かめましょう。")
        }
    }

    private func nextStep(_ cause: ToneCause) -> String {
        switch cause {
        case .memory:
            return L("声に出す前に、心の中で「\(ToneLabel.name(slip.written))」と言ってから言いましょう")
        case .rule:
            return L("手本を聞いて、「\(char)」を\(ToneLabel.name(slip.wanted))で言いましょう")
        case .hearing:
            return L("先に耳を慣らしましょう。下の練習で、この2つを聞き分けます")
        case .saying:
            return Self.sayHint(slip.wanted)
        }
    }

    /// How to move the voice for a tone (the next step when the cause is the voice, and the voice practice's hint).
    static func sayHint(_ tone: Int) -> String {
        switch tone {
        case 1: L("高い声のまま、まっすぐ伸ばしましょう")
        case 2: L("低めから始めて、最後を一気に上げましょう")
        case 3: L("いちばん低い声まで下げて、低いまま終わりましょう")
        default: L("高い所から、短く一気に落としましょう")
        }
    }

    // MARK: - Loading

    /// The model's voice and the same recording with the syllable in the tone the try sounded like; the cause as far
    /// as the records give it.
    private func prepare() async {
        if finding == nil {
            finding = preset ?? ToneTriage.guess(slip, last: ToneTriageRecords.last(slip), listening: ListeningRecords.current)
        }
        guard right.isEmpty, let clip = await ModelVoice.load(word), let range = ToneVariants.range(of: clip.take) else {
            loading = false
            return
        }
        let take = clip.take, samples = clip.samples
        let change = ToneVariants.Change(syllable: slip.syllable, from: slip.wanted, to: slip.heard)
        let made = await Task.detached(priority: .userInitiated) {
            ToneVariants.make(samples, take: take, range: range, change: change)
        }.value
        right = samples
        changed = made ?? []
        loading = false
    }
}
