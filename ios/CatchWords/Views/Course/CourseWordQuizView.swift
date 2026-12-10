import SwiftUI

/// The 単語 step's 小テスト: ten questions on the lesson's words (`CourseQuiz`) — heard and written (the characters
/// chosen), from the meaning, and said aloud on the pronunciation work's pass line (「通じた」 is right, three tries).
/// 80% passes the step and opens the next one (`CourseStore.record`).
struct CourseWordQuizView: View {
    let place: CoursePlace
    let book: Book
    @Environment(\.dismiss) private var dismiss
    @Environment(DexStore.self) private var dex
    @State private var store = CourseStore.shared
    @State private var questions: [CourseQuiz.Question] = []
    @State private var index = 0
    @State private var picked: String?
    /// Each question's answer, right or wrong, in order.
    @State private var results: [Bool] = []
    @State private var finished = false
    @State private var speech = SpokenTurn(source: .review)
    @State private var micReady: Bool?
    @State private var sayVerdict: Bool?
    /// The phone could not hear this say question: the learner marks it after hearing the model.
    @State private var selfMark = false
    @State private var seed = UInt64.random(in: 0..<UInt64.max)
    #if DEBUG
    /// CI's pictures (`-uiPreview study-wquiz…`): these words instead of the wordbook's, a question of this kind on screen
    /// (or the result), with no microphone asked.
    var previewWords: [CourseQuiz.Word]? = nil
    var previewKind: CourseQuiz.Kind? = nil
    var previewDone = false
    #endif

    private var current: CourseQuiz.Question? { questions.indices.contains(index) ? questions[index] : nil }
    private var answered: Bool { picked != nil || sayVerdict != nil }
    private var score: Int { CourseQuiz.score(correct: results.filter { $0 }.count, total: questions.count) }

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

    @ViewBuilder private func question(_ q: CourseQuiz.Question) -> some View {
        VStack(alignment: .leading, spacing: 18) {
            switch q.kind {
            case .listen:
                Text(L("聞こえた言葉はどれ？"))
                    .scaledFont(size: 15, weight: .bold)
                    .foregroundStyle(Theme.muted)
                Button { SoundService.shared.speak(q.word.word) } label: {
                    Image(systemName: "speaker.wave.2.fill")
                        .font(.system(size: 34, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(width: 96, height: 96)
                        .background(Circle().fill(Theme.brandGradient))
                        .shadow(color: Theme.primary.opacity(0.3), radius: 12, y: 5)
                }
                .buttonStyle(PressableStyle(scale: 0.95))
                .frame(maxWidth: .infinity)
                .accessibilityLabel(L("発音を聞く"))
                choices(q)
            case .meaning:
                Text(L("「\(q.word.gloss)」はどれ？"))  // lang-ok: the meaning was written in the owner's language
                    .scaledFont(size: 24, weight: .heavy)
                    .foregroundStyle(Theme.foreground)
                    .fixedSize(horizontal: false, vertical: true)
                choices(q)
            case .say:
                Text(L("声に出して言ってみよう"))
                    .scaledFont(size: 15, weight: .bold)
                    .foregroundStyle(Theme.muted)
                VStack(spacing: 8) {
                    Text(verbatim: q.word.word)
                        .scaledFont(size: 48, weight: .heavy)
                        .foregroundStyle(Theme.foreground)
                        .taiwanGlyphs()
                    Text(q.word.gloss)  // lang-ok: the meaning was written in the owner's language
                        .scaledFont(size: 16)
                        .foregroundStyle(Theme.muted)
                    if answered || selfMark {
                        Text(verbatim: q.word.pinyin)
                            .scaledFont(size: 17, weight: .semibold)
                            .foregroundStyle(Theme.primaryInk)
                    }
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 24)
                .background(RoundedRectangle(cornerRadius: 28, style: .continuous).fill(Theme.card))
                .shadow(color: .black.opacity(0.05), radius: 10, y: 3)
                if case .heard = speech.state {
                    SpokenGateLine(turn: speech)
                        .frame(maxWidth: .infinity)
                }
                if let v = sayVerdict {
                    verdictLine(v)
                }
            }
        }
        .animation(.easeOut(duration: 0.25), value: picked)
        .animation(.easeOut(duration: 0.25), value: sayVerdict)
    }

    private func choices(_ q: CourseQuiz.Question) -> some View {
        VStack(spacing: 10) {
            ForEach(q.choices, id: \.self) { c in
                let right = c == q.word.word
                let chosen = picked == c
                Button { choose(c, q) } label: {
                    HStack {
                        Text(verbatim: c)
                            .scaledFont(size: 26, weight: .bold)
                            .foregroundStyle(Theme.foreground)
                            .taiwanGlyphs()
                        Spacer(minLength: 0)
                        if picked != nil && (right || chosen) {
                            Image(systemName: right ? "checkmark.circle.fill" : "xmark.circle.fill")
                                .font(.system(size: 22, weight: .semibold))
                                .foregroundStyle(right ? Theme.ok : Theme.destructive)
                        }
                    }
                    .padding(.horizontal, 18)
                    .frame(maxWidth: .infinity, minHeight: 64)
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
            if picked != nil {
                HStack(spacing: 8) {
                    Text(verbatim: q.word.pinyin)
                        .scaledFont(size: 15, weight: .semibold)
                        .foregroundStyle(Theme.primaryInk)
                    Text(q.word.gloss)  // lang-ok: the meaning was written in the owner's language
                        .scaledFont(size: 15)
                        .foregroundStyle(Theme.muted)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.top, 4)
            }
        }
    }

    private func verdictLine(_ right: Bool) -> some View {
        Label(right ? L("通じました") : L("今回は不正解。手本を聞いて、あとで復習しましょう。"),
              systemImage: right ? "checkmark.circle.fill" : "xmark.circle.fill")
            .scaledFont(size: 15, weight: .semibold)
            .foregroundStyle(right ? Theme.ok : Theme.destructive)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder private func bottomButton(_ q: CourseQuiz.Question) -> some View {
        Group {
            if answered {
                mainButton(L("次の問題へ"), icon: "arrow.right", tint: Theme.primary) { next() }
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
        if let words = previewWords {
            micReady = true
            questions = CourseQuiz.questions(words, canSpeak: true, seed: 11)
            if previewDone {
                results = questions.indices.map { $0 != 2 && $0 != 7 }
                finished = true
            } else if let kind = previewKind, let i = questions.firstIndex(where: { $0.kind == kind }) {
                index = i
                results = Array(repeating: true, count: i)
            }
            return
        }
        #endif
        await dex.loadBookWords(book.stickerIds)
        let words: [CourseQuiz.Word] = book.ordered.compactMap { e in
            guard let w = dex.current(e.stickerId)?.word else { return nil }
            return CourseQuiz.Word(id: e.stickerId, word: w.headword, pinyin: w.pinyin ?? "", zhuyin: w.readingZhuyin ?? "",
                                   gloss: ReaderLanguage.gloss(ReaderLanguage.shown(w.meaningJa)))
        }
        if micReady == nil { micReady = await speech.authorize() && speech.isAvailable }
        questions = CourseQuiz.questions(words, canSpeak: micReady == true, seed: seed)
        index = 0
        results = []
        picked = nil
        sayVerdict = nil
        finished = false
        prepare()
    }

    /// The question on screen gets ready: its word heard (listen) or the pass line loaded (say).
    private func prepare() {
        guard let q = current else { return }
        switch q.kind {
        case .listen: SoundService.shared.speak(q.word.word)
        case .say: speech.prepare(q.word.word, zhuyin: q.word.zhuyin.isEmpty ? nil : q.word.zhuyin,
                                  pinyin: q.word.pinyin.isEmpty ? nil : q.word.pinyin)
        case .meaning: break
        }
    }

    private func choose(_ c: String, _ q: CourseQuiz.Question) {
        guard picked == nil else { return }
        picked = c
        let right = c == q.word.word
        results.append(right)
        if right {
            SoundService.shared.play(.c6Choose, volume: 0.5)
            Haptics.success()
        } else {
            Haptics.warning()
        }
        SoundService.shared.speak(q.word.word)
    }

    private func mic(_ q: CourseQuiz.Question) {
        if speech.state == .listening {
            speech.end()
            return
        }
        SoundService.shared.stopSpeaking()
        Haptics.selection()
        speech.listen(expected: q.word.word, seconds: max(4, Double(q.word.word.count) * 0.6 + 2.5),
                      zhuyin: q.word.zhuyin.isEmpty ? nil : q.word.zhuyin, pinyin: q.word.pinyin.isEmpty ? nil : q.word.pinyin)
    }

    private func heard(_ state: SpokenTurn.State) {
        guard let q = current, q.kind == .say, sayVerdict == nil else { return }
        switch state {
        case .heard(let text):
            switch speech.step(said: WordRecognizer.matches(text, headword: q.word.word)) {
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
                SoundService.shared.speak(q.word.word)
            }
        case .failed:
            // This phone cannot hear Chinese by itself: the word is said in the head, the model heard, and marked.
            micReady = false
            selfMark = true
            SoundService.shared.speak(q.word.word)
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
        picked = nil
        sayVerdict = nil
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
            await store.record(.words, at: place, score: s,
                               detail: ["kinds": questions.map(\.kind.rawValue), "right": results])
        }
    }
}
