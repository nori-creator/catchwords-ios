import SwiftUI

/// 復習・じっくり (owner 2026-12-05〜06): one question a word, its form from the word's memory stage (`ReviewPlan`) —
/// choose a chunk and say it, say a chunk, tell the similar words apart in a sentence, say a sentence with the chunk
/// named, answer a question with the pattern named. Never the word alone. Saying is the main thing
/// (「実際に発音とかタイプ、入力する問題をメインに」): the button is the microphone, and the screen turns blue while it
/// listens, smoothly, on every turn (the drill's blue — owner 2026-12-07 「毎回」).
///
/// The answer is heard through the pronunciation work's pass line (`SpokenTurn` — owner 2026-12-07: 「復習…で別のコード
/// セクションで作ってる発音機能が使えるようにして」; 12-06: 「台湾人がそれを認識できるか…もう一回言わせる、また不合格
/// にする」): a chunk or a sentence of up to six syllables is passed by `SpeakGate` (its badge: 合格 and the score, or
/// もう一度 / 不正解 with what was off and how to say it; a tap opens the full feedback), three tries and it is wrong.
/// A longer sentence or the learner's own answer is heard only (`ReviewJudge` on what the phone heard): three misses show
/// the model and the learner marks it — the phone's listening of a long sentence is not the learner's fault. A pass after
/// a miss is Hard. Where the phone cannot listen, or the learner turns the voice off, the answer is said in the head, the
/// model is shown, and the learner marks it (11-29 「今は話せない」).
struct ReviewDeepView: View {
    @State var model: StudyReviewModel
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @State private var speech = SpokenTurn(source: .review)
    @State private var micReady = false
    @State private var asked = false
    @State private var silent = false
    @State private var turn: Turn = .idle
    @State private var helped = false
    @State private var formulaShown = false
    @State private var blue = false
    /// The question's own height (the prompt, the formula, the answers): the room above it holds the word's picture,
    /// and the answers sit at the bottom, by the thumb (owner 2026-12-10: 「選択肢が上すぎる」).
    @State private var contentHeight: CGFloat = 0

    private enum Turn: Equatable {
        /// Not the learner's turn to speak (choosing, or the question being heard).
        case idle
        /// The question is being heard.
        case question
        /// Listening (or, silent, waiting for the tap after saying it in the head).
        case listening
        /// Not heard well: the button listens again.
        case retry
        /// The model is shown; the learner marks whether they said it.
        case mark
    }

    var body: some View {
        ZStack {
            background
            switch model.phase {
            case .loading:
                StudyLoading()
            case .empty(let reason):
                StudyEmpty(reason: reason) { dismiss() }
            case .finished:
                if model.isTest {
                    ReviewTestSummary(model: model, again: { Task { await model.start() } }, close: { dismiss() })
                } else {
                    ReviewSummary(model: model, again: { Task { await model.start() } }, close: { dismiss() })
                }
            case .asking, .answered:
                if let q = model.current {
                    VStack(spacing: 0) {
                        top(q)
                        GeometryReader { geo in
                            ScrollView {
                                let free = max(0, geo.size.height - contentHeight - 36)
                                let picture = pictureHeight(q, free: free)
                                VStack(spacing: 0) {
                                    if picture > 0 {
                                        WordPictureStage(headword: q.headword, revealsWord: model.phase == .answered)
                                            .frame(height: picture)
                                            .transition(.opacity)
                                    }
                                    Color.clear.frame(height: max(0, free - picture))
                                    middle(q)
                                        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { contentHeight = $0 }
                                }
                                .padding(.horizontal, 16)
                                .padding(.vertical, 18)
                                .frame(maxWidth: 560)
                                .frame(maxWidth: .infinity)
                            }
                            .scrollBounceBehavior(.basedOnSize)
                        }
                        bottom(q)
                    }
                }
            }
        }
        .animation(.easeInOut(duration: 0.3), value: turn)
        .animation(.easeInOut(duration: 0.3), value: model.phase)
        .task { await model.start() }
        .task(id: beginKey) { await begin() }
        .onChange(of: speech.state) { _, state in heard(state) }
        .onChange(of: model.chosenRight) { _, right in
            if right, let q = model.current { yourTurn(q) }
        }
        .onChange(of: model.answer) { before, answer in
            // Only when the answer is given (not when its next day arrives from the server).
            guard before == nil, let answer, let q = model.current else { return }
            speech.stop()
            setBlue(false)
            turn = .idle
            if answer.correct {
                SoundService.shared.play(.c6Choose, volume: 0.5)
            } else {
                SoundService.shared.speak(q.expected)
            }
        }
        .onDisappear {
            speech.stop()
            SoundService.shared.stopSpeaking()
        }
    }

    /// A question on screen and waiting for its answer (the flow starts when both are so).
    private var beginKey: String { model.phase == .asking ? model.current?.id ?? "" : "" }

    private var ink: Color { onBlue ? .white : Theme.foreground }
    private var sub: Color { onBlue ? .white.opacity(0.8) : Theme.muted }
    private var onBlue: Bool { blue }

    // MARK: the flow

    private func begin() async {
        guard let q = model.current, model.phase == .asking else { return }
        turn = .idle
        helped = false
        formulaShown = q.showsFormula
        if !asked {
            asked = true
            // CI's pictures: the microphone is not asked for (its prompt would cover the screen).
            micReady = model.isPreview ? true : await speech.authorize() && speech.isAvailable
            if !micReady { silent = true }
        }
        // The pass line readies the target's reading and native band while the question is heard.
        speech.known = [q.headword] + q.keys
        // What was said is corrected against the chunk's formula (owner 2026-12-09: 「必ずその指定のその学習している型を使って」).
        speech.context = q.form.speaks
            ? SpokenCheck.Context(formula: q.formula.isEmpty ? nil : SpokenCheck.formulaText(q.formula), keys: q.keys,
                                  question: q.question, headword: q.headword)
            : SpokenCheck.Context()
        speech.prepare(q.form.speaks && q.form != .ownAnswer ? q.expected : nil)
        if let question = q.question {
            turn = .question
            try? await Task.sleep(for: .milliseconds(300))
            await SoundService.shared.speakAndWait(question)
            guard !Task.isCancelled, model.current?.id == q.id else { return }
            turn = .idle
        }
        model.startTiming()
        if q.form.speaks, q.form != .chooseSay { yourTurn(q) }
    }

    private func yourTurn(_ q: ReviewQuestion) {
        turn = .listening
        setBlue(true)
        SoundService.shared.play(.ponOpen, volume: 0.5)
        Haptics.selection()
        guard !silent, micReady, !model.isPreview else { return }
        listen(q)
    }

    private func listen(_ q: ReviewQuestion) {
        speech.listen(expected: q.form == .ownAnswer ? nil : q.expected,
                      seconds: max(5, Double(q.expected.count) * 0.5 + 2.5))
    }

    private func heard(_ state: SpokenTurn.State) {
        guard let q = model.current, turn == .listening, model.phase == .asking else { return }
        switch state {
        case .heard(let text):
            // A gated answer: the pass line decides (the text is not read). One heard only: what the phone heard.
            switch speech.step(said: ReviewJudge.judge(text, q)) {
            case .next:
                model.said(true, helped: helped || speech.misses > 0)
            case .again:
                Haptics.warning()
                turn = .retry
            case .wrong:
                if speech.check != nil {
                    model.said(false, helped: helped)
                } else {
                    Haptics.warning()
                    showModel(q)
                }
            }
        case .failed:
            micReady = false
            silent = true
        default:
            break
        }
    }

    /// The model is shown and heard; the learner marks it.
    private func showModel(_ q: ReviewQuestion) {
        speech.stop()
        turn = .mark
        setBlue(false)
        SoundService.shared.speak(q.expected)
    }

    private func mainButton(_ q: ReviewQuestion) {
        if model.phase == .answered {
            SoundService.shared.stopSpeaking()
            model.next()
            return
        }
        switch turn {
        case .question:
            if let question = q.question { SoundService.shared.speak(question) }
        case .listening:
            if silent || !micReady { showModel(q) } else { speech.end() }
        case .retry:
            turn = .listening
            listen(q)
        case .idle, .mark:
            break
        }
    }

    /// ヒント: the formula when it is hidden, else the model heard. The answer then counts as helped (Hard).
    private func hint(_ q: ReviewQuestion) {
        helped = true
        if !formulaShown {
            withAnimation(.easeOut(duration: 0.25)) { formulaShown = true }
        } else {
            SoundService.shared.speak(q.expected)
        }
    }

    /// The word's picture above the question, in the room the question leaves (at most 220): none where the room is too
    /// small to make it out, and none before a 使い分け is answered (the picture would name the word that fits).
    private func pictureHeight(_ q: ReviewQuestion, free: CGFloat) -> CGFloat {
        guard WordPictures.shared.picture(q.headword) != nil || model.phase == .answered else { return 0 }
        guard q.form != .contrast || model.phase == .answered else { return 0 }
        let h = min(220, free - 16)
        return h >= 110 ? h : 0
    }

    private func setBlue(_ on: Bool) {
        guard on != blue else { return }
        withAnimation(.easeInOut(duration: on ? 0.68 : 0.85)) { blue = on }
    }

    // MARK: the screen

    private var background: some View {
        GeometryReader { geo in
            ZStack {
                Theme.background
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

    private func top(_ q: ReviewQuestion) -> some View {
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
                VStack(spacing: 2) {
                    Text(q.form.name)  // lang-ok: the app's own words (L)
                        .scaledFont(size: 15, weight: .bold)
                        .foregroundStyle(ink)
                    if model.isTest {
                        // The lesson's test: its questions are not the word's stage.
                        Text(L("小テスト"))
                            .scaledFont(size: 12, weight: .semibold)
                            .foregroundStyle(sub)
                    } else {
                        HStack(spacing: 5) {
                            Circle().fill(onBlue ? Color.white : q.stage.color).frame(width: 7, height: 7)
                            Text(L("段\(q.stage.rawValue)"))
                                .scaledFont(size: 12, weight: .semibold, monospacedDigit: true)
                                .foregroundStyle(sub)
                        }
                    }
                }
                Spacer()
                Text(verbatim: "\(model.index + 1) / \(model.total)")
                    .scaledFont(size: 13, weight: .semibold, monospacedDigit: true)
                    .foregroundStyle(sub)
                    .frame(minWidth: 32, alignment: .trailing)
            }
            GeometryReader { g in
                ZStack(alignment: .leading) {
                    Capsule().fill(onBlue ? Color.white.opacity(0.25) : Theme.border)
                    Capsule().fill(onBlue ? Color.white : Theme.primary)
                        .frame(width: model.total == 0 ? 0 : g.size.width * CGFloat(model.index) / CGFloat(model.total))
                }
            }
            .frame(height: 4)
            .animation(.easeOut(duration: 0.3), value: model.index)
        }
        .padding(.horizontal, 16)
        .padding(.top, 8)
    }

    @ViewBuilder
    private func middle(_ q: ReviewQuestion) -> some View {
        let answered = model.phase == .answered
        VStack(spacing: 18) {
            prompt(q)
            if formulaShown, q.form != .contrast {
                formula(q)
                    .transition(.opacity.combined(with: .offset(y: 6)))
            }
            switch q.form {
            case .chooseSay, .pick:
                VStack(spacing: 10) {
                    ForEach(q.options, id: \.self) { option in
                        chunkRow(option, q: q)
                    }
                }
            case .contrast:
                HStack(spacing: 10) {
                    ForEach(q.options, id: \.self) { option in
                        chip(option)
                    }
                }
            case .sayChunk, .saySentence, .ownAnswer:
                EmptyView()
            }
            if answered || turn == .mark {
                result(q)
                    .transition(.opacity.combined(with: .offset(y: 8)))
            }
            // A sentence heard three times without being made out is marked by the learner: its score still shows.
            if q.form.speaks, answered || turn == .retry || turn == .mark {
                SpokenGateLine(turn: speech, roomy: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .animation(.easeOut(duration: 0.3), value: speech.check)
        .animation(.easeOut(duration: 0.3), value: speech.sentence != nil)
        .animation(.easeOut(duration: 0.3), value: speech.isScoring)
        .animation(.easeOut(duration: 0.3), value: speech.correction)
        .animation(.easeOut(duration: 0.3), value: speech.isChecking)
    }

    /// What is asked: the meaning (or the sentence to say, or the question heard, or the sentence with its blank).
    @ViewBuilder
    private func prompt(_ q: ReviewQuestion) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(instruction(q))
                .scaledFont(size: 13, weight: .bold)
                .foregroundStyle(sub)
            switch q.form {
            case .contrast:
                blankSentence(q)
                if !q.ask.isEmpty {
                    Text(q.ask)
                        .scaledFont(size: 15)
                        .foregroundStyle(sub)
                        .fixedSize(horizontal: false, vertical: true)
                }
            case .ownAnswer:
                HStack(alignment: .center, spacing: 12) {
                    Text(q.question ?? "")
                        .scaledFont(size: 25, weight: .semibold)
                        .foregroundStyle(ink)
                        .taiwanGlyphs()
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    SpeakerButton(text: q.question ?? "", size: 40)
                }
                if model.phase == .answered, !q.ask.isEmpty {
                    Text(q.ask)
                        .scaledFont(size: 15)
                        .foregroundStyle(sub)
                }
            default:
                Text(q.ask)
                    .scaledFont(size: q.form == .saySentence ? 23 : 27, weight: .heavy)
                    .foregroundStyle(ink)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(18)
        .background(RoundedRectangle(cornerRadius: 24, style: .continuous)
            .fill(onBlue ? Color.white.opacity(0.14) : Theme.card))
        .shadow(color: .black.opacity(onBlue ? 0 : 0.05), radius: 12, y: 4)
    }

    private func instruction(_ q: ReviewQuestion) -> String {
        switch q.form {
        case .pick, .chooseSay: model.chosenRight ? L("言ってみましょう") : L("この意味のチャンクを選んで、言う")
        case .sayChunk: L("この意味を中国語のチャンクで言う")
        case .contrast: L("空いている所に入る語は？")
        case .saySentence: L("この文を、下の形を使って中国語で言う")
        case .ownAnswer: L("質問に、下の型を使って自分のことを答える")
        }
    }

    /// The sentence with its blank: an empty box, then the right word in it once answered.
    private func blankSentence(_ q: ReviewQuestion) -> some View {
        let filled = model.phase == .answered
        return WrapRow(spacing: 0, lineSpacing: 8, centered: false) {
            ForEach(Array(q.before.enumerated()), id: \.offset) { _, ch in
                Text(String(ch)).scaledFont(size: 25, weight: .semibold).foregroundStyle(ink)
            }
            Group {
                if filled {
                    Text(q.right)
                        .scaledFont(size: 25, weight: .heavy)
                        .foregroundStyle(onBlue ? .white : Theme.primaryInk)
                        .padding(.horizontal, 4)
                        .overlay(alignment: .bottom) {
                            Rectangle().fill(onBlue ? Color.white : Theme.primaryInk).frame(height: 2)
                        }
                } else {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .stroke(onBlue ? Color.white.opacity(0.7) : Theme.primary, style: StrokeStyle(lineWidth: 2))
                        .frame(width: CGFloat(max(2, q.right.count)) * 26 + 8, height: 34)
                        .padding(.horizontal, 3)
                }
            }
            ForEach(Array(q.after.enumerated()), id: \.offset) { _, ch in
                Text(String(ch)).scaledFont(size: 25, weight: .semibold).foregroundStyle(ink)
            }
        }
        .taiwanGlyphs()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(q.before + "＿＿" + q.after)
    }

    /// この形で｜the formula named (a light card on the blue too, so its colours stay).
    private func formula(_ q: ReviewQuestion) -> some View {
        HStack(spacing: 10) {
            Text(q.form == .ownAnswer || q.form == .saySentence ? L("この形で") : L("型"))  // lang-ok: the app's own words
                .scaledFont(size: 12, weight: .bold)
                .foregroundStyle(Theme.muted)
            FormulaBlocks(parts: q.formula, size: 20, centered: false)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Theme.card))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(Theme.border, lineWidth: onBlue ? 0 : 1))
        .environment(\.colorScheme, onBlue ? .light : colorScheme)
    }

    private func chunkRow(_ option: ReviewQuestion.Option, q: ReviewQuestion) -> some View {
        let state = rowState(option, q: q)
        return HStack(spacing: 10) {
            Text(option.text)
                .scaledFont(size: 22, weight: .semibold)
                .foregroundStyle(state == .faded ? sub : ink)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
                .taiwanGlyphs()
                .frame(maxWidth: .infinity, alignment: .leading)
            if state == .right {
                Image(systemName: "checkmark.circle.fill").font(.system(size: 22, weight: .semibold)).foregroundStyle(Theme.ok)
            } else if state == .wrong {
                Image(systemName: "xmark.circle.fill").font(.system(size: 22, weight: .semibold)).foregroundStyle(Theme.destructive)
            }
            SpeakerButton(text: option.text, size: 36)
        }
        .padding(.leading, 16)
        .padding(.trailing, 8)
        .frame(minHeight: 58)
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous)
            .fill(onBlue ? Color.white.opacity(state == .right ? 0.24 : 0.1) : state.fill))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous)
            .stroke(state.stroke, lineWidth: state == .plain || state == .faded ? 0 : 2))
        .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .onTapGesture {
            guard model.phase == .asking, !model.chosenRight else { return }
            SoundService.shared.play(.c6PickTick1, volume: 0.45)
            model.choose(option)
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
    }

    private func chip(_ option: ReviewQuestion.Option) -> some View {
        let answered = model.phase == .answered
        let chosen = model.answer?.chosen == option.text
        let color: Color = !answered ? Theme.primary : option.right ? Theme.ok : chosen ? Theme.destructive : Theme.border
        return Button {
            guard model.phase == .asking else { return }
            SoundService.shared.play(.c6PickTick1, volume: 0.45)
            model.choose(option)
        } label: {
            Text(option.text)
                .scaledFont(size: 24, weight: .bold)
                .foregroundStyle(answered && !option.right && !chosen ? Theme.muted : Theme.foreground)
                .taiwanGlyphs()
                .lineLimit(1)
                .minimumScaleFactor(0.6)
                .frame(maxWidth: .infinity, minHeight: 60)
                .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(Theme.card))
                .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).stroke(color, lineWidth: 2))
        }
        .buttonStyle(.plain)
        .disabled(answered)
    }

    private enum RowState {
        case plain, right, wrong, faded

        var fill: Color {
            switch self {
            case .plain: Theme.surface2
            case .right: Theme.ok.opacity(0.14)
            case .wrong: Theme.destructive.opacity(0.1)
            case .faded: Theme.surface2.opacity(0.5)
            }
        }

        var stroke: Color {
            switch self {
            case .right: Theme.ok
            case .wrong: Theme.destructive
            default: .clear
            }
        }
    }

    private func rowState(_ option: ReviewQuestion.Option, q: ReviewQuestion) -> RowState {
        if model.chosenRight { return option.right ? .right : .faded }
        guard let a = model.answer else { return .plain }
        if option.right { return .right }
        if option.text == a.chosen { return .wrong }
        return .faded
    }

    /// The answer: the model (the chunk, the sentence, an example answer), its sound, the note, and the next day.
    private func result(_ q: ReviewQuestion) -> some View {
        let a = model.answer
        return VStack(alignment: .leading, spacing: 12) {
            if let a {
                HStack(spacing: 8) {
                    Image(systemName: a.correct ? "checkmark.circle.fill" : "arrow.uturn.left.circle.fill")
                        .font(.system(size: 20, weight: .semibold))
                        .foregroundStyle(a.correct ? Theme.ok : Theme.destructive)
                    Text(a.correct ? (a.hard ? L("正解（少し時間がかかりました）")
                                                : L("正解です")) : model.isTest ? L("不正解") : L("もう一度出ます"))
                        .scaledFont(size: 16, weight: .bold)
                        .foregroundStyle(Theme.foreground)
                    Spacer()
                    if let d = a.nextDays {
                        Text(L("次は\(d)日後"))
                            .scaledFont(size: 13, weight: .semibold, monospacedDigit: true)
                            .foregroundStyle(Theme.muted)
                    } else if a.unsaved {
                        Text(L("保存できませんでした"))
                            .scaledFont(size: 13, weight: .semibold)
                            .foregroundStyle(Theme.muted)
                    }
                }
            }
            if q.form != .contrast {
                Text(q.form == .ownAnswer ? L("答えの例") : L("お手本"))  // lang-ok: the app's own words
                    .scaledFont(size: 12, weight: .bold)
                    .foregroundStyle(Theme.muted)
                HStack(alignment: .center, spacing: 12) {
                    PatternSentence(text: q.expected, units: nil, size: q.expected.count > 12 ? 24 : 28, marks: q.marks,
                                    showsReading: false)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    SpeakerButton(text: q.expected, size: 40)
                }
            }
            if !q.note.isEmpty {
                Text(q.note)  // lang-ok: shown through ReaderLanguage.shown in ReviewPlan
                    .scaledFont(size: 15)
                    .foregroundStyle(Theme.foreground)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 20, style: .continuous).fill(Theme.card))
        .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).stroke(Theme.border, lineWidth: 1))
        .environment(\.colorScheme, onBlue ? .light : colorScheme)
    }

    // MARK: the bottom

    @ViewBuilder
    private func bottom(_ q: ReviewQuestion) -> some View {
        VStack(spacing: 14) {
            if turn == .mark, model.phase == .asking {
                Text(L("言えましたか？"))
                    .scaledFont(size: 14, weight: .semibold)
                    .foregroundStyle(Theme.muted)
                HStack(spacing: 12) {
                    Button { model.markInHead(false) } label: {
                        Text(L("言えなかった"))
                            .scaledFont(size: 17, weight: .bold)
                            .foregroundStyle(Theme.foreground)
                            .frame(maxWidth: .infinity, minHeight: 54)
                            .background(Capsule().fill(Theme.surface2))
                    }
                    .buttonStyle(.plain)
                    Button { model.markInHead(true) } label: {
                        Text(L("言えた"))
                            .scaledFont(size: 17, weight: .bold)
                            .foregroundStyle(.white)
                            .frame(maxWidth: .infinity, minHeight: 54)
                            .background(Capsule().fill(Theme.primary))
                    }
                    .buttonStyle(.plain)
                }
                .frame(maxWidth: 560)
                .padding(.horizontal, 16)
            } else {
                Text(caption(q))
                    .scaledFont(size: 14, weight: .semibold)
                    .foregroundStyle(blue ? .white.opacity(0.85) : Theme.muted)
                    .frame(minHeight: 20)
                HStack(spacing: 36) {
                    small(icon: "lightbulb", title: L("ヒント")) { hint(q) }
                        .opacity(showsTools(q) ? 1 : 0)
                        .disabled(!showsTools(q))
                    Button { mainButton(q) } label: {
                        Image(systemName: icon(q))
                            .font(.system(size: 30, weight: .semibold))
                            .foregroundStyle(blue ? Theme.primary : .white)
                            .frame(width: 80, height: 80)
                            .background(Circle().fill(blue ? Color.white : Theme.primary))
                            .overlay {
                                if turn == .listening, !silent, micReady {
                                    Circle().stroke(Color.white.opacity(0.6), lineWidth: 3)
                                        .scaleEffect(1 + speech.level * 0.35)
                                        .animation(.easeOut(duration: 0.12), value: speech.level)
                                }
                            }
                            .contentTransition(.symbolEffect(.replace))
                    }
                    .buttonStyle(.plain)
                    .opacity(buttonActive(q) ? 1 : 0.35)
                    .disabled(!buttonActive(q))
                    .accessibilityLabel(caption(q))
                    small(icon: silent ? "mic.slash.fill" : "mic.fill", title: L("声なし")) {
                        silent.toggle()
                        if silent, turn == .listening { speech.stop() }
                        if !silent, turn == .listening, micReady { listen(q) }
                    }
                    .opacity(q.form.speaks && model.phase == .asking ? 1 : 0)
                    .disabled(!q.form.speaks || model.phase != .asking || !micReady)
                }
            }
        }
        .padding(.bottom, 24)
    }

    private func showsTools(_ q: ReviewQuestion) -> Bool {
        model.phase == .asking && (turn == .listening || turn == .retry)
    }

    private func buttonActive(_ q: ReviewQuestion) -> Bool {
        if model.phase == .answered { return true }
        return turn != .idle
    }

    private func icon(_ q: ReviewQuestion) -> String {
        if model.phase == .answered { return "arrow.right" }
        switch turn {
        case .question: return "speaker.wave.2.fill"
        case .listening: return silent || !micReady ? "checkmark" : "mic.fill"
        case .retry: return "arrow.clockwise"
        case .idle, .mark: return q.form == .contrast || q.form == .pick || q.form == .chooseSay ? "hand.tap" : "mic.fill"
        }
    }

    private func caption(_ q: ReviewQuestion) -> String {
        if model.phase == .answered { return L("次へ") }
        switch turn {
        case .question: return L("質問を聞いています")
        case .listening:
            if silent || !micReady { return L("心の中で言ったら、タップ") }
            return speech.state == .judging ? L("聞き取っています…") : L("あなたの番です")
        case .retry: return L("もう一度言ってみましょう")
        case .idle, .mark: return L("選んでください")
        }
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
}

/// The lesson's 小テスト at its end: the score, passed or not (80% opens the next step), each chunk asked with its mark,
/// and もう一度 until it passes.
struct ReviewTestSummary: View {
    let model: StudyReviewModel
    let again: () -> Void
    let close: () -> Void

    var body: some View {
        let passed = model.score >= CourseProgress.passMark
        ZStack {
            VStack(spacing: 0) {
                ScrollView {
                    VStack(spacing: 12) {
                        Text(verbatim: "\(model.score)%")
                            .scaledFont(size: 72, weight: .heavy, monospacedDigit: true)
                            .foregroundStyle(passed ? Theme.primary : Theme.foreground)
                            .padding(.top, 36)
                        Text(passed ? L("合格！次の段が開きました") : L("80%で合格です。もう一度挑戦しましょう"))
                            .scaledFont(size: 20, weight: .bold)
                            .foregroundStyle(Theme.foreground)
                            .multilineTextAlignment(.center)
                        Text(L("\(model.correctCount)/\(model.results.count)問 正解"))
                            .scaledFont(size: 15, weight: .semibold, monospacedDigit: true)
                            .foregroundStyle(Theme.muted)
                        VStack(spacing: 0) {
                            ForEach(Array(model.results.enumerated()), id: \.offset) { i, r in
                                HStack(spacing: 12) {
                                    Image(systemName: r.correct ? "checkmark.circle.fill" : "xmark.circle.fill")
                                        .font(.system(size: 20, weight: .semibold))
                                        .foregroundStyle(r.correct ? Theme.ok : Theme.destructive)
                                    Text(r.question.chunk)
                                        .scaledFont(size: 18, weight: .semibold)
                                        .foregroundStyle(Theme.foreground)
                                        .taiwanGlyphs()
                                        .lineLimit(1)
                                        .minimumScaleFactor(0.7)
                                    Spacer()
                                    SpeakerButton(text: r.question.chunk, size: 32)
                                }
                                .padding(.horizontal, 16)
                                .frame(minHeight: 52)
                                if i < model.results.count - 1 {
                                    Divider().padding(.leading, 48)
                                }
                            }
                        }
                        .background(RoundedRectangle(cornerRadius: 20, style: .continuous).fill(Theme.card))
                        .padding(.horizontal, 16)
                        .padding(.top, 10)
                    }
                    .frame(maxWidth: 560)
                    .frame(maxWidth: .infinity)
                }
                VStack(spacing: 10) {
                    if !passed {
                        Button(action: again) {
                            Text(L("もう一度"))
                                .scaledFont(size: 17, weight: .bold)
                                .foregroundStyle(.white)
                                .frame(maxWidth: .infinity, minHeight: 54)
                                .background(Capsule().fill(Theme.primary))
                        }
                        .buttonStyle(.plain)
                    }
                    Button(L("閉じる"), action: close)
                        .font(.system(size: 17, weight: .semibold))
                        .frame(minHeight: 44)
                }
                .frame(maxWidth: 560)
                .padding(.horizontal, 16)
                .padding(.bottom, 16)
            }
            ConfettiRain(running: passed)
                .allowsHitTesting(false)
        }
    }
}
