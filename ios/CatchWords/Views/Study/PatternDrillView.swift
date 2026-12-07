import SwiftUI

/// The pattern drill for a grammar point (the learning mode, 2026-12-06 — owner: 「アウトプットは今作っている、この単語の
/// アウトプット方法、その型を使って、真似てアウトプットするっていうのを文法でもやりたい」): the word drill's ① 改 with the
/// pattern's phrases in its slots. Five stages, about a minute:
///
/// 1. わかる — three examples heard, with their readings and meanings (the only place the reader's language is shown);
/// 2. まねる 4 — hear, then say; the first two with the whole sentence, the last two with the pattern's words hidden
///    behind a box (heard, not read — owner 2026-12-06: 「前半2回（文を全部）・後半2回」);
/// 3. 型で言う 3 — the formula and a cue (2–3 words), say the sentence; it appears after;
/// 4. 言い直す 2 — hear a spoken sentence without the pattern, say it with the pattern;
/// 5. 質問だけ 2 — hear a question, answer with the pattern; nothing on the screen but the button.
///
/// Readings show in わかる and まねる only (owner 2026-12-06: 「わかる まねるまではピンイン、注音を書いて。それ以降は
/// いらない」). The learner's turn turns the screen blue (第12版 ④, chosen 2026-12-06), moving in smoothly — never a flash
/// (「チカチカさせると、ユーザーが目がくらむから…スムーズな移行」), on every turn and back to white for the model
/// (owner 2026-12-07 「毎回」). The turn is heard and scored by the pronunciation coach (`SpokenTurn` — owner 2026-12-07:
/// 「型のドリルで別のコードセクションで作ってる発音機能が使えるようにして」): said or not from what the phone heard,
/// and for a sentence of up to 8 syllables the coach's score under it, with its one fix. A score below 85 waits for the
/// learner (read the fix, say it again, or go on); a good one goes on by itself. Where the phone cannot listen, or the
/// learner turns the voice off, the turn is said in the head and tapped (11-29 「今は話せない」).
struct PatternDrillView: View {
    let drill: PatternDrill
    /// Called when the learner leaves the summary (the turns said, of the turns to say): the 予習・じっくり goes on.
    var onDone: ((Int, Int) -> Void)? = nil
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @State private var readings = GrammarReadings()
    @State private var speech = SpokenTurn()
    /// Saying a said turn once more for the score (not counted again).
    @State private var again = false
    /// Which end of a turn may still move on by itself (a new try or a new end makes an older one stale).
    @State private var ending = 0
    @State private var index = 0
    @State private var phase: Phase = .model
    @State private var revealed = false
    @State private var fails = 0
    @State private var saidCount = 0
    @State private var silent = false
    @State private var micReady = false
    @State private var blue = false
    @State private var finished = false

    enum Phase: Equatable {
        /// The model (or the question) is being heard.
        case model
        /// わかる: heard; the button goes on.
        case heard
        /// The learner's turn: listening (or, silent, waiting for the tap).
        case yourTurn
        /// Not heard well: the button listens again.
        case retry
        /// Done: said (true), shown after two misses (false), said in the head (nil).
        case done(Bool?)
    }

    init(point: GrammarPoint) {
        drill = PatternDrill(id: point.id, formula: point.formula, turns: DrillTurn.make(point))
    }

    init(drill: PatternDrill, onDone: ((Int, Int) -> Void)? = nil) {
        self.drill = drill
        self.onDone = onDone
    }

    private var turns: [DrillTurn] { drill.turns }
    /// The stages this drill has (a word's short drill has three).
    private var stages: [DrillTurn.Stage] { DrillTurn.Stage.allCases.filter { s in turns.contains { $0.stage == s } } }
    private var turn: DrillTurn? { turns[safe: index] }

    var body: some View {
        ZStack {
            background
            if finished {
                summary
            } else if let turn {
                VStack(spacing: 0) {
                    top(turn)
                    Spacer(minLength: 12)
                    middle(turn)
                        .padding(.horizontal, 20)
                    Spacer(minLength: 12)
                    bottom(turn)
                }
            }
        }
        .animation(.easeInOut(duration: 0.32), value: revealed)
        .animation(.easeInOut(duration: 0.32), value: phase)
        .task {
            await readings.load(turns.filter(\.showsReading).map(\.sentence))
        }
        .task(id: index) { await run() }
        .onChange(of: speech.state) { _, state in heard(state) }
        .onDisappear { speech.stop() }
    }

    // MARK: the flow

    private func run() async {
        guard let turn, !finished else { return }
        if index == 0 {
            micReady = await speech.authorize() && speech.isAvailable
            if !micReady { silent = true }
        }
        revealed = false
        fails = 0
        again = false
        phase = .model
        setBlue(false, for: turn)
        // The coach readies the sentence's reading and native band while the model is heard.
        speech.prepare(turn.speaks && !turn.freeAnswer ? turn.expected : nil)
        if let audio = turn.audio {
            try? await Task.sleep(for: .milliseconds(350))
            await SoundService.shared.speakAndWait(audio)
        }
        guard !Task.isCancelled else { return }
        guard turn.speaks else {
            phase = .heard
            return
        }
        yourTurn(turn)
    }

    private func yourTurn(_ turn: DrillTurn) {
        phase = .yourTurn
        setBlue(true, for: turn)
        SoundService.shared.play(.ponOpen, volume: 0.5)
        Haptics.selection()
        guard !silent, micReady else { return }
        listen(turn)
    }

    private func listen(_ turn: DrillTurn) {
        speech.listen(expected: turn.freeAnswer ? nil : turn.expected,
                      seconds: max(5, Double(turn.expected.count) * 0.45 + 2))
    }

    private func heard(_ state: SpokenTurn.State) {
        guard let turn, phase == .yourTurn else { return }
        switch state {
        case .heard(let text):
            if again {
                // Said once more for the score: the turn was already said.
                finish(turn, said: true)
                return
            }
            let ok = turn.freeAnswer
                ? DrillJudge.answered(text, keys: turn.keys)
                : DrillJudge.said(text, expected: turn.expected, keys: turn.keys)
            if ok {
                saidCount += 1
                finish(turn, said: true)
            } else {
                fails += 1
                if fails >= 2 {
                    finish(turn, said: false)
                } else {
                    phase = .retry
                    Haptics.warning()
                }
            }
        case .failed:
            micReady = false
            silent = true
        default:
            break
        }
    }

    /// The turn is over: the sentence shows; a miss hears the model once more; then the next turn.
    private func finish(_ turn: DrillTurn, said: Bool?) {
        speech.stop()
        revealed = true
        phase = .done(said)
        if said == true {
            SoundService.shared.play(.c6Choose, volume: 0.55)
            Haptics.success()
        }
        // A score under 85 waits: the learner reads the one fix, says it again, or goes on with the button.
        ending += 1
        let total = said == true ? speech.verdict?.score?.total : nil
        if let total, total < ProsodyScore.good { return }
        let at = index
        let mine = ending
        Task {
            if said != true { await SoundService.shared.speakAndWait(turn.expected) }
            try? await Task.sleep(for: .milliseconds(said == true ? (total == nil ? 900 : 1500) : 600))
            // The learner may have gone on already (the button in 「次へ」), or be saying it again.
            guard index == at, !finished, ending == mine else { return }
            advance()
        }
    }

    private func advance() {
        guard !finished else { return }
        let before = turn?.stage
        if index + 1 >= turns.count {
            speech.stop()
            withAnimation(.easeInOut(duration: 0.4)) { blue = false; finished = true }
            SoundService.shared.play(.c6CatchJingle, volume: 0.6)
            return
        }
        index += 1
        if let after = turn?.stage, after != before { SoundService.shared.play(.c6StagePad, volume: 0.45) }
    }

    private func mainButton() {
        guard let turn else { return }
        switch phase {
        case .model:
            if let audio = turn.audio { SoundService.shared.speak(audio) }
        case .heard:
            advance()
        case .yourTurn:
            // Said in the head; or, listening, the learner has finished speaking: judge what was heard now.
            if silent || !micReady { finish(turn, said: nil) } else { speech.end() }
        case .retry:
            phase = .yourTurn
            listen(turn)
        case .done:
            advance()
        }
    }

    private func hint() {
        guard let turn else { return }
        revealed = true
        SoundService.shared.speak(turn.expected)
    }

    /// もう一度: a said turn, said again for the coach's score (the sentence stays on the screen).
    private func sayAgain() {
        guard let turn, case .done(true) = phase, micReady, !silent else { return }
        again = true
        ending += 1
        phase = .yourTurn
        setBlue(true, for: turn)
        SoundService.shared.play(.ponOpen, volume: 0.5)
        Haptics.selection()
        listen(turn)
    }

    /// The coach scored this turn (the line under the sentence, and もう一度 instead of ヒント).
    private var scored: Bool {
        if case .done(true) = phase { return speech.verdict != nil }
        return false
    }

    /// The screen turns blue on every one of the learner's turns and back to white for the model (owner, 2026-12-07:
    /// 「毎回」 — of 毎回 · つづけて · 下だけ). It opens smoothly, never flashes (12-06 「チカチカさせると…目がくらむ」).
    private func setBlue(_ on: Bool, for turn: DrillTurn) {
        guard on != blue else { return }
        withAnimation(.easeInOut(duration: on ? 0.68 : 0.85)) { blue = on }
    }

    // MARK: the screen

    private var onBlue: Bool { blue }
    private var turnOver: Bool { if case .done = phase { true } else { false } }
    private var ink: Color { onBlue ? .white : Theme.foreground }
    private var sub: Color { onBlue ? .white.opacity(0.78) : Theme.muted }

    private var background: some View {
        GeometryReader { geo in
            ZStack {
                Theme.background
                // From the button at the bottom, a soft-edged circle opens over the screen (0.68 s); it fades away (0.85 s).
                let r = hypot(geo.size.width, geo.size.height) * 1.15
                Circle()
                    .fill(Color(light: 0x0A6CF0, dark: 0x0B5ED7))
                    .frame(width: r * 2, height: r * 2)
                    .blur(radius: 24)
                    .scaleEffect(blue ? 1 : 0.02)
                    .opacity(blue ? 1 : 0)
                    .position(x: geo.size.width / 2, y: geo.size.height - 90)
            }
            .ignoresSafeArea()
        }
        .ignoresSafeArea()
        .accessibilityHidden(true)
    }

    private func top(_ turn: DrillTurn) -> some View {
        VStack(spacing: 10) {
            HStack(spacing: 10) {
                Button { speech.stop(); dismiss() } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(sub)
                        .frame(width: 32, height: 32)
                        .background(Circle().fill(onBlue ? Color.white.opacity(0.16) : Theme.surface2))
                }
                .buttonStyle(.plain)
                .accessibilityLabel(L("閉じる"))
                Spacer()
                VStack(spacing: 1) {
                    Text(turn.stage.name)
                        .scaledFont(size: 15, weight: .bold)
                        .foregroundStyle(ink)
                    Text(verbatim: "\(turn.number) / \(turn.ofStage)")
                        .scaledFont(size: 12, weight: .semibold, monospacedDigit: true)
                        .foregroundStyle(sub)
                }
                Spacer()
                Color.clear.frame(width: 32, height: 32)
            }
            stageBar(turn)
        }
        .padding(.horizontal, 16)
        .padding(.top, 8)
    }

    /// The five stages as five segments; the current one fills as its turns go by.
    private func stageBar(_ turn: DrillTurn) -> some View {
        HStack(spacing: 5) {
            ForEach(stages, id: \.self) { stage in
                GeometryReader { geo in
                    let all = turns.filter { $0.stage == stage }.count
                    let done = stage.rawValue < turn.stage.rawValue ? all
                        : stage == turn.stage ? turn.number - (turnOver ? 0 : 1) : 0
                    ZStack(alignment: .leading) {
                        Capsule().fill(onBlue ? Color.white.opacity(0.25) : Theme.border)
                        Capsule().fill(onBlue ? Color.white : Theme.primary)
                            .frame(width: all == 0 ? 0 : geo.size.width * CGFloat(done) / CGFloat(all))
                    }
                }
                .frame(height: 4)
            }
        }
        .animation(.easeOut(duration: 0.3), value: index)
    }

    @ViewBuilder
    private func middle(_ turn: DrillTurn) -> some View {
        VStack(spacing: 18) {
            if turn.stage != .question {
                formulaBox
            }
            switch turn.stage {
            case .understand, .imitate:
                PatternSentence(text: turn.sentence, units: readings(turn.sentence), size: sentenceSize(turn.sentence),
                                marks: turn.marks, hideMarks: turn.hidesKeys && !revealed,
                                color: ink, markColor: onBlue ? .white : Theme.primaryInk)
                    .frame(maxWidth: .infinity)
                if turn.stage == .understand, let meaning = turn.meaning {
                    Text(ReaderLanguage.shown(meaning))
                        .scaledFont(size: 16)
                        .foregroundStyle(sub)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                }
            case .pattern:
                if let cue = turn.cue {
                    Text(cue)
                        .scaledFont(size: 22, weight: .semibold)
                        .foregroundStyle(ink)
                        .padding(.horizontal, 18)
                        .padding(.vertical, 12)
                        .background(RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .fill(onBlue ? Color.white.opacity(0.16) : Theme.inset))
                        .taiwanGlyphs()
                }
                answer(turn)
            case .rephrase:
                Label {
                    Text(L("型で言い直す"))
                } icon: {
                    Image(systemName: "arrow.triangle.2.circlepath")
                }
                .scaledFont(size: 14, weight: .bold)
                .foregroundStyle(sub)
                answer(turn)
            case .question:
                VStack(spacing: 10) {
                    Image(systemName: "ear")
                        .font(.system(size: 30, weight: .semibold))
                        .foregroundStyle(sub)
                    Text(L("質問を聞いて、型で答える"))
                        .scaledFont(size: 15, weight: .semibold)
                        .foregroundStyle(sub)
                }
                answer(turn)
            }
            if case .done(true) = phase, turn.speaks {
                SpokenScoreLine(turn: speech, model: turn.expected)
            }
        }
        .frame(maxWidth: 560)
        .animation(.easeOut(duration: 0.3), value: speech.verdict)
    }

    /// 型｜the formula, small, above the sentence (12-05: 「公式は…お手本のうえに配置」). On the blue it stays a light card
    /// (its blocks keep their colours there).
    private var formulaBox: some View {
        HStack(spacing: 10) {
            Text(L("型"))
                .scaledFont(size: 12, weight: .bold)
                .foregroundStyle(Theme.muted)
            FormulaBlocks(parts: drill.formula, size: 17, centered: false)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Theme.card))
        .shadow(color: .black.opacity(onBlue ? 0 : 0.05), radius: 10, y: 3)
        .environment(\.colorScheme, onBlue ? .light : colorScheme)
    }

    /// The sentence the learner should have said: shown once the turn is over (or after ヒント).
    @ViewBuilder
    private func answer(_ turn: DrillTurn) -> some View {
        if revealed {
            PatternSentence(text: turn.expected, units: nil, size: sentenceSize(turn.expected), marks: turn.marks,
                            showsReading: false, color: ink, markColor: onBlue ? .white : Theme.primaryInk)
                .frame(maxWidth: .infinity)
                .transition(.opacity.combined(with: .offset(y: 6)))
        }
    }

    private func sentenceSize(_ s: String) -> CGFloat {
        switch s.count {
        case ...8: 36
        case ...12: 32
        case ...16: 28
        default: 25
        }
    }

    private func bottom(_ turn: DrillTurn) -> some View {
        VStack(spacing: 14) {
            Text(caption(turn))
                .scaledFont(size: 14, weight: .semibold)
                .foregroundStyle(blue ? .white.opacity(0.85) : Theme.muted)
                .frame(minHeight: 20)
            HStack(spacing: 36) {
                Group {
                    if scored {
                        small(icon: "arrow.counterclockwise", title: L("もう一度"), action: sayAgain)
                    } else {
                        small(icon: "lightbulb", title: L("ヒント"), action: hint)
                    }
                }
                .opacity(turn.speaks ? 1 : 0)
                .disabled(!turn.speaks)
                Button(action: mainButton) {
                    Image(systemName: buttonIcon(turn))
                        .font(.system(size: 30, weight: .semibold))
                        .foregroundStyle(blue ? Theme.primary : .white)
                        .frame(width: 80, height: 80)
                        .background(Circle().fill(blue ? Color.white : Theme.primary))
                        .overlay {
                            if phase == .yourTurn, !silent, micReady {
                                Circle().stroke(Color.white.opacity(0.6), lineWidth: 3)
                                    .scaleEffect(1 + speech.level * 0.35)
                                    .animation(.easeOut(duration: 0.12), value: speech.level)
                            }
                        }
                        .contentTransition(.symbolEffect(.replace))
                }
                .buttonStyle(.plain)
                .accessibilityLabel(caption(turn))
                small(icon: silent ? "mic.slash.fill" : "mic.fill", title: L("声なし")) {
                    silent.toggle()
                    if silent, phase == .yourTurn { speech.stop() }
                }
                .opacity(turn.speaks ? 1 : 0)
                .disabled(!turn.speaks || !micReady)
            }
        }
        .padding(.bottom, 26)
    }

    private func small(icon: String, title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 5) {
                Image(systemName: icon).font(.system(size: 17, weight: .semibold))
                Text(title).scaledFont(size: 11.5, weight: .semibold)
            }
            .foregroundStyle(blue ? .white.opacity(0.9) : Theme.muted)
            .frame(width: 56, height: 52)
        }
        .buttonStyle(.plain)
    }

    private func buttonIcon(_ turn: DrillTurn) -> String {
        switch phase {
        case .model: "speaker.wave.2.fill"
        case .heard: "arrow.right"
        case .yourTurn: silent || !micReady ? "checkmark" : "mic.fill"
        case .retry: "arrow.clockwise"
        case .done(let said): said == true ? "checkmark" : "arrow.right"
        }
    }

    private func caption(_ turn: DrillTurn) -> String {
        switch phase {
        case .model: turn.stage == .question ? L("質問を聞いています") : L("お手本を聞いています")
        case .heard: L("次へ")
        case .yourTurn:
            silent || !micReady ? L("心の中で言ったら、タップ")
                : speech.state == .judging ? L("聞き取っています…") : L("あなたの番です")
        case .retry: L("もう一度言ってみましょう")
        case .done(let said): said == true ? L("言えました") : said == nil ? L("答えを確かめましょう") : L("お手本を聞いて、次へ")
        }
    }

    // MARK: the end

    private var summary: some View {
        VStack(spacing: 18) {
            Spacer()
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 64, weight: .semibold))
                .foregroundStyle(Theme.ok)
            Text(L("できました"))
                .scaledFont(size: 28, weight: .bold)
                .foregroundStyle(Theme.foreground)
            FormulaBlocks(parts: drill.formula, size: 26)
                .padding(.horizontal, 20)
            Text(L("\(turns.filter(\.speaks).count)回のうち\(saidCount)回 言えました"))
                .scaledFont(size: 16, weight: .semibold)
                .foregroundStyle(Theme.muted)
            Spacer()
            VStack(spacing: 12) {
                Button {
                    saidCount = 0
                    finished = false
                    index = 0
                } label: {
                    Text(L("もう一度"))
                        .scaledFont(size: 17, weight: .bold)
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity, minHeight: 54)
                        .background(Capsule().fill(Theme.primary))
                }
                .buttonStyle(.plain)
                Button {
                    onDone?(saidCount, turns.filter(\.speaks).count)
                    dismiss()
                } label: {
                    Text(onDone == nil ? L("閉じる") : L("次へ"))
                        .scaledFont(size: 16, weight: .semibold)
                        .foregroundStyle(Theme.primaryInk)
                        .frame(maxWidth: .infinity, minHeight: 48)
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 24)
            .padding(.bottom, 24)
        }
    }
}

/// A drill to run: the formula over it and its turns (a grammar point's five stages, or a word chunk's short drill).
struct PatternDrill: Identifiable {
    let id: String
    let formula: [GrammarPart]
    let turns: [DrillTurn]
}

/// One turn of the pattern drill.
struct DrillTurn: Equatable {
    enum Stage: Int, CaseIterable {
        case understand, imitate, pattern, rephrase, question

        var name: String {
            switch self {
            case .understand: L("わかる")
            case .imitate: L("まねる")
            case .pattern: L("型で言う")
            case .rephrase: L("言い直す")
            case .question: L("質問だけ")
            }
        }
    }

    let stage: Stage
    /// The turn's place in its stage (1-based) and how many the stage has.
    let number: Int
    let ofStage: Int
    /// What is on the screen (わかる, まねる).
    let sentence: String
    /// What the learner should say (the sentence, the rephrased one, the model answer).
    let expected: String
    /// What is heard first (the model, the spoken sentence, the question).
    let audio: String?
    let keys: [String]
    let marks: [String]
    let meaning: String?
    let cue: String?
    let hidesKeys: Bool
    let speaks: Bool
    let freeAnswer: Bool

    var showsReading: Bool { stage == .understand || stage == .imitate }

    /// わかる 3 → まねる 4 (2 whole, 2 with the pattern's words hidden) → 型で言う 3 → 言い直す 2 → 質問だけ 2.
    static func make(_ point: GrammarPoint) -> [DrillTurn] {
        var out: [DrillTurn] = []
        let examples = Array(point.examples.prefix(3))
        for (i, ex) in examples.enumerated() {
            out.append(DrillTurn(stage: .understand, number: i + 1, ofStage: examples.count, sentence: ex.zh, expected: ex.zh,
                                 audio: ex.zh, keys: point.keys, marks: ex.marks, meaning: ex.meaning, cue: nil, // lang-ok: shown through ReaderLanguage.shown in the view
                                 hidesKeys: false, speaks: false, freeAnswer: false))
        }
        let items = point.drill.items
        let imitate = Array(items.prefix(4))
        for (i, it) in imitate.enumerated() {
            let keys = it.keys ?? point.keys
            out.append(DrillTurn(stage: .imitate, number: i + 1, ofStage: imitate.count, sentence: it.zh, expected: it.zh,
                                 audio: it.zh, keys: keys, marks: keys, meaning: nil, cue: nil,
                                 hidesKeys: i >= 2, speaks: true, freeAnswer: false))
        }
        let rest = items.count > 4 ? Array(items.dropFirst(4).prefix(3)) : Array(items.prefix(3))
        for (i, it) in rest.enumerated() {
            let keys = it.keys ?? point.keys
            out.append(DrillTurn(stage: .pattern, number: i + 1, ofStage: rest.count, sentence: it.zh, expected: it.zh,
                                 audio: nil, keys: keys, marks: keys, meaning: nil, cue: it.cue,
                                 hidesKeys: false, speaks: true, freeAnswer: false))
        }
        let rephrase = Array(point.drill.rephrase.prefix(2))
        for (i, r) in rephrase.enumerated() {
            let keys = r.keys ?? point.keys
            out.append(DrillTurn(stage: .rephrase, number: i + 1, ofStage: rephrase.count, sentence: r.to, expected: r.to,
                                 audio: r.from, keys: keys, marks: keys, meaning: nil, cue: nil,
                                 hidesKeys: false, speaks: true, freeAnswer: false))
        }
        let questions = Array(point.drill.questions.prefix(2))
        for (i, q) in questions.enumerated() {
            let keys = q.keys ?? point.keys
            out.append(DrillTurn(stage: .question, number: i + 1, ofStage: questions.count, sentence: q.answer, expected: q.answer,
                                 audio: q.ask, keys: keys, marks: keys, meaning: nil, cue: nil,
                                 hidesKeys: false, speaks: true, freeAnswer: true))
        }
        return out
    }
}
