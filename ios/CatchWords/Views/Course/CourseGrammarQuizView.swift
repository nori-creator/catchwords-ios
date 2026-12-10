import SwiftUI

/// The 文法 step's 小テスト: ten questions from the lesson's written grammar pages (`CourseGrammarQuiz`) — which
/// sentence is right, putting an example back in order, and saying a sentence with the pattern from its cue (on the
/// pronunciation work's pass line, the pattern's words heard in order). 80% passes the step (`CourseStore.record`).
/// The same look as the words quiz (`CourseWordQuizView`).
struct CourseGrammarQuizView: View {
    let place: CoursePlace
    let points: [GrammarPoint]
    @Environment(\.dismiss) private var dismiss
    @State private var store = CourseStore.shared
    @State private var questions: [CourseGrammarQuiz.Question] = []
    @State private var index = 0
    /// pick: the sentence chosen.
    @State private var picked: String?
    /// order: the tiles put in so far (indexes into the question's shuffled tiles) and whether it was checked.
    @State private var placed: [Int] = []
    @State private var orderVerdict: Bool?
    @State private var results: [Bool] = []
    @State private var finished = false
    @State private var speech = SpokenTurn(source: .review)
    @State private var micReady: Bool?
    @State private var sayVerdict: Bool?
    @State private var selfMark = false
    @State private var seed = UInt64.random(in: 0..<UInt64.max)
    #if DEBUG
    /// CI's pictures (`-uiPreview study-gquiz…`): a question of this kind on screen, or the result, with no microphone asked.
    var previewKind: CourseGrammarQuiz.Kind? = nil
    var previewDone = false
    #endif

    private var current: CourseGrammarQuiz.Question? { questions.indices.contains(index) ? questions[index] : nil }
    private var answered: Bool { picked != nil || orderVerdict != nil || sayVerdict != nil }
    private var score: Int { CourseGrammarQuiz.score(correct: results.filter { $0 }.count, total: questions.count) }

    var body: some View {
        ZStack {
            AppBackground()
            VStack(spacing: 0) {
                topBar
                if finished {
                    resultView
                } else if let q = current {
                    ScrollView {
                        question(q)
                            .frame(maxWidth: 560)
                            .padding(.horizontal, 16)
                            .padding(.top, 12)
                            .frame(maxWidth: .infinity)
                    }
                    bottomButton(q)
                } else {
                    Spacer()
                    ProgressView()
                    Spacer()
                }
            }
            ConfettiRain(running: finished && score >= CourseProgress.passMark)
                .allowsHitTesting(false)
        }
        .task { await start() }
        .onDisappear {
            speech.stop()
            SoundService.shared.stopSpeaking()
        }
        .onChange(of: speech.state) { _, s in heard(s) }
    }

    /// A drill cue's words: 「學臺語 · 嗎」 → 學臺語, 嗎.
    nonisolated static func cueWords(_ cue: String) -> [String] {
        cue.components(separatedBy: CharacterSet(charactersIn: "·・･"))
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
    }

    // MARK: Parts

    private var topBar: some View {
        HStack(spacing: 12) {
            Button { dismiss() } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(Theme.muted)
                    .frame(width: 32, height: 32)
                    .background(Circle().fill(Theme.surface2))
            }
            .buttonStyle(.plain)
            .accessibilityLabel(L("閉じる"))
            GeometryReader { g in
                ZStack(alignment: .leading) {
                    Capsule().fill(Theme.surface2)
                    Capsule().fill(Theme.primary)
                        .frame(width: g.size.width * CGFloat(finished ? 1 : Double(results.count) / Double(max(1, questions.count))))
                }
            }
            .frame(height: 6)
            Text(verbatim: "\(min(index + 1, max(1, questions.count)))/\(max(1, questions.count))")
                .scaledFont(size: 13, weight: .bold)
                .monospacedDigit()
                .foregroundStyle(Theme.muted)
                .opacity(finished ? 0 : 1)
        }
        .padding(.horizontal, 16)
        .padding(.top, 8)
        .padding(.bottom, 4)
    }

    @ViewBuilder private func question(_ q: CourseGrammarQuiz.Question) -> some View {
        VStack(alignment: .leading, spacing: 18) {
            if let p = points.first(where: { $0.id == q.pointId }) {
                FormulaBlocks(parts: p.formula, size: 17, centered: false)
            }
            switch q.kind {
            case .pick:
                Text(L("正しい文はどれ？"))
                    .scaledFont(size: 22, weight: .heavy)
                    .foregroundStyle(Theme.foreground)
                pickChoices(q)
            case .order:
                Text(L("正しい順に並べよう"))
                    .scaledFont(size: 22, weight: .heavy)
                    .foregroundStyle(Theme.foreground)
                if !q.prompt.isEmpty {
                    Text(q.prompt)  // lang-ok: the page's meaning, written in the reader's language when it was made
                        .scaledFont(size: 15)
                        .foregroundStyle(Theme.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
                orderBoard(q)
            case .say:
                Text(L("型を使って言ってみよう"))
                    .scaledFont(size: 22, weight: .heavy)
                    .foregroundStyle(Theme.foreground)
                VStack(spacing: 12) {
                    // The cue's words as chips under what they are for (「學臺語・嗎」 on one line read as one odd word).
                    Text(L("使う言葉"))
                        .scaledFont(size: 13, weight: .bold)
                        .foregroundStyle(Theme.muted)
                    WrapRow(spacing: 8, lineSpacing: 8, centered: true) {
                        ForEach(Array(Self.cueWords(q.prompt).enumerated()), id: \.offset) { _, w in
                            Text(verbatim: w)
                                .scaledFont(size: 24, weight: .bold)
                                .foregroundStyle(Theme.foreground)
                                .lineLimit(1)
                                .fixedSize()
                                .padding(.horizontal, 14)
                                .padding(.vertical, 8)
                                .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Theme.surface2))
                                .taiwanGlyphs()
                        }
                    }
                    if answered || selfMark {
                        Text(verbatim: q.answer)
                            .scaledFont(size: 19, weight: .semibold)
                            .foregroundStyle(Theme.primaryInk)
                            .multilineTextAlignment(.center)
                            .taiwanGlyphs()
                    }
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 24)
                .padding(.horizontal, 16)
                .background(RoundedRectangle(cornerRadius: 28, style: .continuous).fill(Theme.card))
                .shadow(color: .black.opacity(0.05), radius: 10, y: 3)
                if case .heard = speech.state {
                    SpokenGateLine(turn: speech)
                        .frame(maxWidth: .infinity)
                }
                if let v = sayVerdict { verdictLine(v) }
            }
        }
        .animation(.easeOut(duration: 0.25), value: picked)
        .animation(.easeOut(duration: 0.25), value: orderVerdict)
        .animation(.easeOut(duration: 0.25), value: sayVerdict)
    }

    private func pickChoices(_ q: CourseGrammarQuiz.Question) -> some View {
        VStack(spacing: 10) {
            ForEach(q.choices, id: \.self) { c in
                let right = c == q.answer
                let chosen = picked == c
                Button { choose(c, q) } label: {
                    HStack(alignment: .top, spacing: 10) {
                        Text(verbatim: c)
                            .scaledFont(size: 20, weight: .semibold)
                            .foregroundStyle(Theme.foreground)
                            .multilineTextAlignment(.leading)
                            .fixedSize(horizontal: false, vertical: true)
                            .taiwanGlyphs()
                        Spacer(minLength: 0)
                        if picked != nil && (right || chosen) {
                            Image(systemName: right ? "checkmark.circle.fill" : "xmark.circle.fill")
                                .font(.system(size: 22, weight: .semibold))
                                .foregroundStyle(right ? Theme.ok : Theme.destructive)
                        }
                    }
                    .padding(.horizontal, 18)
                    .padding(.vertical, 16)
                    .frame(maxWidth: .infinity, minHeight: 64, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: 20, style: .continuous).fill(Theme.card))
                    .overlay {
                        if picked != nil && (right || chosen) {
                            RoundedRectangle(cornerRadius: 20, style: .continuous)
                                .strokeBorder(right ? Theme.ok : Theme.destructive, lineWidth: 2)
                        }
                    }
                    .shadow(color: .black.opacity(0.04), radius: 6, y: 2)
                    .contentShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
                }
                .buttonStyle(PressableStyle(scale: 0.98))
                .disabled(picked != nil)
            }
            if picked != nil, !q.note.isEmpty {
                Text(q.note)  // lang-ok: the page's note, written in the reader's language when it was made
                    .scaledFont(size: 15)
                    .foregroundStyle(Theme.muted)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.top, 4)
            }
        }
    }

    /// The sentence being built on top (a tile tapped there goes back), the tiles left below.
    private func orderBoard(_ q: CourseGrammarQuiz.Question) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            WrapRow(spacing: 8, lineSpacing: 8) {
                ForEach(Array(placed.enumerated()), id: \.offset) { slot, i in
                    tile(q.choices[i], filled: true) {
                        guard orderVerdict == nil else { return }
                        Haptics.selection()
                        placed.remove(at: slot)
                    }
                }
            }
            .frame(maxWidth: .infinity, minHeight: 64, alignment: .topLeading)
            .padding(12)
            .background(RoundedRectangle(cornerRadius: 20, style: .continuous).fill(Theme.card))
            .overlay {
                if let v = orderVerdict {
                    RoundedRectangle(cornerRadius: 20, style: .continuous)
                        .strokeBorder(v ? Theme.ok : Theme.destructive, lineWidth: 2)
                }
            }
            WrapRow(spacing: 8, lineSpacing: 8) {
                ForEach(Array(q.choices.enumerated()), id: \.offset) { i, t in
                    if !placed.contains(i) {
                        tile(t, filled: false) {
                            guard orderVerdict == nil else { return }
                            SoundService.shared.play(.c6Tick1, volume: 0.35)
                            Haptics.selection()
                            placed.append(i)
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if let v = orderVerdict {
                verdictLine(v)
                if !v {
                    Text(verbatim: q.tiles.joined())
                        .scaledFont(size: 19, weight: .semibold)
                        .foregroundStyle(Theme.primaryInk)
                        .fixedSize(horizontal: false, vertical: true)
                        .taiwanGlyphs()
                }
            }
        }
    }

    private func tile(_ text: String, filled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(verbatim: text)
                .scaledFont(size: 20, weight: .semibold)
                .foregroundStyle(filled ? Theme.primaryInk : Theme.foreground)
                .taiwanGlyphs()
                .padding(.horizontal, 14)
                .frame(minHeight: 44)
                .background(RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(filled ? Theme.primary.opacity(0.1) : Theme.card))
                .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(filled ? Theme.primary.opacity(0.35) : Theme.surface2, lineWidth: 1))
        }
        .buttonStyle(PressableStyle(scale: 0.96))
    }

    private func verdictLine(_ right: Bool) -> some View {
        Label(right ? L("正解") : L("今回は不正解。正しい文を見て、あとで復習しましょう。"),
              systemImage: right ? "checkmark.circle.fill" : "xmark.circle.fill")
            .scaledFont(size: 15, weight: .semibold)
            .foregroundStyle(right ? Theme.ok : Theme.destructive)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder private func bottomButton(_ q: CourseGrammarQuiz.Question) -> some View {
        Group {
            if answered {
                mainButton(L("次の問題へ"), icon: "arrow.right", tint: Theme.primary) { next() }
            } else if q.kind == .order {
                mainButton(L("答え合わせ"), icon: "checkmark", tint: Theme.primary) { check(q) }
                    .disabled(placed.count < q.choices.count)
                    .opacity(placed.count < q.choices.count ? 0.45 : 1)
            } else if q.kind == .say && selfMark {
                HStack(spacing: 10) {
                    mainButton(L("言えなかった"), icon: "xmark", tint: Theme.muted) { mark(false) }
                    mainButton(L("言えた"), icon: "checkmark", tint: Theme.primary) { mark(true) }
                }
            } else if q.kind == .say {
                let listening = speech.state == .listening
                let judging = speech.state == .judging
                mainButton(judging ? L("聞き取っています…") : listening ? L("言い終わったら押す") : L("言ってみる"),
                           icon: listening ? "stop.fill" : "mic.fill",
                           tint: listening ? Theme.destructive : Theme.primary) { mic(q) }
                    .disabled(judging || micReady == nil)
            }
        }
        .padding(.horizontal, 16)
        .padding(.bottom, 16)
        .frame(maxWidth: 560)
    }

    private func mainButton(_ title: String, icon: String, tint: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: icon)
                .scaledFont(size: 17, weight: .bold)
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity, minHeight: 56)
                .background(tint, in: Capsule())
        }
        .buttonStyle(PressableStyle(scale: 0.98))
    }

    private var resultView: some View {
        let passed = score >= CourseProgress.passMark
        return VStack(spacing: 18) {
            Spacer(minLength: 20)
            Text(verbatim: "\(score)%")
                .scaledFont(size: 72, weight: .heavy)
                .monospacedDigit()
                .foregroundStyle(passed ? Theme.primary : Theme.foreground)
            Text(passed ? L("合格！次の段が開きました") : L("80%で合格です。もう一度挑戦しましょう"))
                .scaledFont(size: 20, weight: .bold)
                .foregroundStyle(Theme.foreground)
                .multilineTextAlignment(.center)
            Text(L("\(results.filter { $0 }.count)/\(questions.count)問 正解"))
                .scaledFont(size: 15, weight: .semibold)
                .foregroundStyle(Theme.muted)
            Spacer(minLength: 20)
            VStack(spacing: 10) {
                if !passed {
                    mainButton(L("もう一度"), icon: "arrow.clockwise", tint: Theme.primary) {
                        seed = UInt64.random(in: 0..<UInt64.max)
                        Task { await start() }
                    }
                }
                Button(L("閉じる")) { dismiss() }
                    .scaledFont(size: 16, weight: .semibold)
                    .foregroundStyle(Theme.primaryInk)
                    .frame(minHeight: 48)
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 20)
        }
        .frame(maxWidth: 560)
        .frame(maxWidth: .infinity)
    }

    // MARK: Flow

    private func start() async {
        #if DEBUG
        if previewKind != nil || previewDone {
            micReady = true
            questions = CourseGrammarQuiz.questions(points, canSpeak: true, seed: 11)
            if previewDone {
                results = questions.indices.map { $0 != 4 }
                finished = true
            } else if let kind = previewKind, let i = questions.firstIndex(where: { $0.kind == kind }) {
                index = i
                results = Array(repeating: true, count: i)
            }
            return
        }
        #endif
        if micReady == nil { micReady = await speech.authorize() && speech.isAvailable }
        questions = CourseGrammarQuiz.questions(points, canSpeak: micReady == true, seed: seed)
        index = 0
        results = []
        reset()
        finished = false
        prepare()
    }

    private func reset() {
        picked = nil
        placed = []
        orderVerdict = nil
        sayVerdict = nil
        selfMark = false
    }

    private func prepare() {
        guard let q = current, q.kind == .say else { return }
        speech.prepare(q.answer)
    }

    private func choose(_ c: String, _ q: CourseGrammarQuiz.Question) {
        guard picked == nil else { return }
        picked = c
        let right = c == q.answer
        results.append(right)
        if right {
            SoundService.shared.play(.c6Choose, volume: 0.5)
            Haptics.success()
        } else {
            Haptics.warning()
        }
        SoundService.shared.speak(q.answer)
    }

    private func check(_ q: CourseGrammarQuiz.Question) {
        guard orderVerdict == nil, placed.count == q.choices.count else { return }
        let right = CourseGrammarQuiz.isRight(placed.map { q.choices[$0] }, q)
        orderVerdict = right
        results.append(right)
        if right {
            SoundService.shared.play(.c6Choose, volume: 0.5)
            Haptics.success()
        } else {
            Haptics.warning()
        }
        SoundService.shared.speak(q.answer)
    }

    private func mic(_ q: CourseGrammarQuiz.Question) {
        if speech.state == .listening {
            speech.end()
            return
        }
        SoundService.shared.stopSpeaking()
        Haptics.selection()
        speech.listen(expected: q.answer, seconds: max(5, Double(q.answer.count) * 0.45 + 2))
    }

    private func heard(_ state: SpokenTurn.State) {
        guard let q = current, q.kind == .say, sayVerdict == nil else { return }
        switch state {
        case .heard(let text):
            switch speech.step(said: DrillJudge.said(text, expected: q.answer, keys: q.keys)) {
            case .next:
                sayVerdict = true
                results.append(true)
                SoundService.shared.play(.c6Choose, volume: 0.5)
                Haptics.success()
            case .again:
                Haptics.warning()
            case .wrong:
                sayVerdict = false
                results.append(false)
                Haptics.warning()
                SoundService.shared.speak(q.answer)
            }
        case .failed:
            // This phone cannot hear Chinese by itself: said in the head, the model heard, and marked.
            micReady = false
            selfMark = true
            SoundService.shared.speak(q.answer)
        default:
            break
        }
    }

    private func mark(_ right: Bool) {
        selfMark = false
        sayVerdict = right
        results.append(right)
        if right { Haptics.success() } else { Haptics.warning() }
    }

    private func next() {
        SoundService.shared.stopSpeaking()
        speech.stop()
        reset()
        if index + 1 < questions.count {
            index += 1
            prepare()
        } else {
            finish()
        }
    }

    private func finish() {
        withAnimation(.easeOut(duration: 0.3)) { finished = true }
        let s = score
        if s >= CourseProgress.passMark {
            SoundService.shared.play(.c6NewBadge, volume: 0.7)
            Haptics.success()
        }
        Task {
            await store.record(.grammar, at: place, score: s,
                               detail: ["kinds": questions.map(\.kind.rawValue), "right": results])
        }
    }
}
