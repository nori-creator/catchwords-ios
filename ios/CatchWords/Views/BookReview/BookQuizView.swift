import SwiftUI

/// The wordbook review's round (③). Light, like the rest of the app (owner 2026-12-10: 「このダークモードやめて」): the
/// word's own picture on top — the generated one, not the photographed page (「画像も撮った画像ではなく画像生成のものに
/// して」) — and the question with its answers at the bottom, where the thumb is (「選択肢が上すぎる」). The Chinese
/// answers carry their sound (「発音ボタンもない」). Its form follows the word's stage (段1–5, each with its colour).
struct BookQuizView: View {
    @State var model: BookQuizModel
    /// The book's title, or 「すべての単語帳」.
    let title: String
    let onClose: () -> Void

    @Environment(DexStore.self) private var dex
    @Environment(BookStore.self) private var books
    /// 聽寫の日 (owner 2026-12-06: 「ティンシェの中で、日にちを設定できるようにしておいて」), opened from 聽寫の練習's top bar.
    @State private var settingDay = false

    var body: some View {
        ZStack {
            AppBackground()
            VStack(spacing: 0) {
                topBar
                switch model.phase {
                case .loading:
                    ProgressView().frame(maxHeight: .infinity)
                case .empty(let reason):
                    emptyView(reason)
                case .asking, .answered:
                    question
                case .finished:
                    BookQuizSummary(model: model, onAgain: { Task { await model.again() } }, onClose: onClose)
                }
            }
        }
        .sheet(isPresented: $settingDay) {
            if let id = model.bookId { DictationDaySheet(bookId: id) }
        }
        .task { await model.start() }
        .onDisappear { model.speech.stop() }
    }

    // MARK: Top

    private var topBar: some View {
        HStack(spacing: 12) {
            Button(action: onClose) {
                Image(systemName: "xmark")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(Theme.muted)
                    .frame(width: 32, height: 32)
                    .background(Circle().fill(Theme.surface2))
            }
            .buttonStyle(.plain)
            .accessibilityLabel(L("閉じる"))
            .accessibilityIdentifier("bookquiz.close")
            if model.total > 0 && model.phase != .finished {
                HStack(spacing: 4) {
                    ForEach(0..<model.total, id: \.self) { i in
                        Capsule()
                            .fill(segmentColor(i))
                            .frame(height: 4)
                    }
                }
                Text(verbatim: "\(min(model.index + 1, model.total)) / \(model.total)")
                    .font(.system(size: 13, weight: .semibold).monospacedDigit())
                    .foregroundStyle(Theme.muted)
            } else {
                Spacer()
            }
            if model.dictation, let id = model.bookId {
                dayButton(books.book(id)?.examDate)
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 6)
        .frame(height: 48)
    }

    /// 聽寫の練習's own 聽寫の日: the day when it is set (「12/9」), else the calendar alone.
    private func dayButton(_ day: Date?) -> some View {
        Button { settingDay = true } label: {
            HStack(spacing: 5) {
                Image(systemName: "calendar")
                    .font(.system(size: 14, weight: .semibold))
                if let day {
                    Text(verbatim: Self.shortDay(day))
                        .font(.system(size: 13, weight: .semibold).monospacedDigit())
                }
            }
            .foregroundStyle(Theme.foreground)
            .padding(.horizontal, day == nil ? 0 : 10)
            .frame(minWidth: 36, minHeight: 36)
            .background(Theme.surface2, in: Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(L("聽寫の日"))
        .accessibilityIdentifier("bookquiz.examDay")
    }

    static func shortDay(_ d: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: L10n.lang)
        f.timeZone = TimeZone(identifier: "Asia/Taipei") ?? .current
        f.setLocalizedDateFormatFromTemplate("Md")
        return f.string(from: d)
    }

    private func segmentColor(_ i: Int) -> Color {
        if i < model.results.count { return model.results[i].correct ? Theme.primary : Theme.destructive }
        if i == model.index { return Theme.primary.opacity(0.35) }
        return Theme.border
    }

    // MARK: Question

    @ViewBuilder private var question: some View {
        if let item = model.current {
            GeometryReader { g in
                questionBody(item, tall: g.size.height > 640)
            }
        }
    }

    /// The picture takes the room the answer leaves; the answer sits at the bottom. A short screen (iPhone SE) writes
    /// without the picture above the pad.
    private func questionBody(_ item: BookQuizItem, tall: Bool) -> some View {
        VStack(spacing: 0) {
            caption(item)
                .padding(.horizontal, 20)
                .padding(.top, 2)
            Group {
                if model.phase == .answered, let outcome = model.outcome {
                    // The pass line's badge on the word said (2026-12-07): 合格 and the score, or 不正解 with what was
                    // off and how to say it.
                    BookQuizResult(item: item, outcome: outcome, last: model.index + 1 >= model.total,
                                   practice: model.dictation, speech: item.kind == .say ? model.speech : nil) { model.next() }
                } else {
                    BookQuizAsk(model: model, item: item, tall: tall)
                }
            }
            .padding(.horizontal, 18)
            .padding(.top, 10)
            .padding(.bottom, 14)
            .frame(maxWidth: 560, maxHeight: .infinity)
            .frame(maxWidth: .infinity)
            .id(item.id + (model.phase == .answered ? "-a" : "-q"))
            .transition(.opacity)
        }
        .environment(\.writingPadSide, tall ? 300 : 236)
        .animation(.easeInOut(duration: 0.25), value: model.phase)
    }

    /// The book the word is from, and the word's stage.
    private func caption(_ item: BookQuizItem) -> some View {
        let book = books.books.first { $0.stickerIds.contains(item.word.stickerId) }
        return HStack {
            Text(book?.title ?? title)
                .scaledFont(size: 12, weight: .semibold)
                .foregroundStyle(Theme.muted)
                .lineLimit(1)
            Spacer(minLength: 8)
            StageChip(stage: item.stage)
        }
    }

    static func day(_ d: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: L10n.lang)
        f.setLocalizedDateFormatFromTemplate("MMMd")
        return f.string(from: d)
    }

    private func emptyView(_ reason: String) -> some View {
        VStack(spacing: 16) {
            Spacer()
            Image(systemName: "checkmark.circle")
                .font(.system(size: 44, weight: .semibold))
                .foregroundStyle(Theme.primary)
            Text(reason)
                .scaledFont(size: 17, weight: .semibold)
                .foregroundStyle(Theme.foreground)
                .multilineTextAlignment(.center)
            Button(action: onClose) {
                Text(L("閉じる"))
                    .scaledFont(size: 16, weight: .semibold)
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity, minHeight: 50)
                    .background(Theme.primary, in: Capsule())
            }
            .buttonStyle(.plain)
            .padding(.top, 10)
            Spacer()
        }
        .padding(.horizontal, 32)
    }
}

/// The stage's chip: its colour and name (段1 見て分かる).
struct StageChip: View {
    let stage: BookStage
    var body: some View {
        HStack(spacing: 6) {
            Circle().fill(stage.color).frame(width: 7, height: 7)
            Text(L("段\(stage.rawValue) \(stage.name)"))
                .scaledFont(size: 11.5, weight: .semibold)
                .lineLimit(1)
        }
        .foregroundStyle(Theme.foreground)
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .background(Theme.surface2, in: Capsule())
    }
}

/// The question: the picture (or the prompt, or the sound) in the room above, then what to do, the prompt and the way to
/// answer at the bottom.
private struct BookQuizAsk: View {
    let model: BookQuizModel
    let item: BookQuizItem
    let tall: Bool

    @Environment(DexStore.self) private var dex
    @State private var revealed = false
    @State private var tones: [Int?] = []
    @State private var order: [String] = []

    private var word: Word? { dex.current(item.word.stickerId)?.word }

    /// Written from the sound alone: 聽寫の練習, or a word whose every character has reached 聽寫.
    private var dictating: Bool {
        item.kind == .write && (model.dictation || WritingLevels.level(word: item.word.headword) == .dictation)
    }

    private var listens: Bool { item.kind == .listenMeaning || item.kind == .listenWord }
    private var hasPicture: Bool { WordPictures.shared.picture(item.word.headword) != nil }
    /// No picture: the prompt itself fills the room above, large (the pad's question keeps it beside the pad).
    private var promptInStage: Bool { !hasPicture && !listens && item.kind != .write }

    var body: some View {
        VStack(spacing: 14) {
            stage
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            VStack(alignment: .leading, spacing: 12) {
                Text(dictating ? L("聞いて書こう（聽寫）") : item.kind.ask)
                    .scaledFont(size: 13, weight: .semibold)
                    .foregroundStyle(Theme.muted)
                if !promptInStage { prompt(big: false) }
                answerArea
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .fixedSize(horizontal: false, vertical: true)
        }
        .onAppear {
            if listens { speak() }
            tones = Array(repeating: nil, count: Tones.of(zhuyin: item.word.zhuyin).count)
            order = []
        }
    }

    private func speak() { SoundService.shared.speak(item.word.headword) }

    @ViewBuilder private var stage: some View {
        if listens {
            VStack(spacing: 10) {
                Button(action: speak) {
                    Image(systemName: "speaker.wave.2.fill")
                        .font(.system(size: 32, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(width: 92, height: 92)
                        .background(Circle().fill(Theme.brandGradient))
                        .shadow(color: Theme.primary.opacity(0.3), radius: 12, y: 5)
                }
                .buttonStyle(PressableStyle(scale: 0.95))
                .accessibilityLabel(L("もう一度聞く"))
                .accessibilityIdentifier("bookquiz.listen")
                Text(L("もう一度聞く"))
                    .scaledFont(size: 13, weight: .semibold)
                    .foregroundStyle(Theme.muted)
            }
        } else if hasPicture, item.kind != .write || tall {
            WordPictureStage(headword: item.word.headword)
        } else if promptInStage {
            prompt(big: true)
                .padding(.horizontal, 8)
        } else {
            Color.clear
        }
    }

    @ViewBuilder private func prompt(big: Bool) -> some View {
        Group {
            switch item.kind {
            case .write where dictating:
                Text(L("\(item.word.headword.count)字"))
                    .scaledFont(size: big ? 34 : 20, weight: .bold)
                    .foregroundStyle(Theme.muted)
            case .meaningToWord, .say, .sayInHead, .write:
                Text(item.word.meaning)
                    .scaledFont(size: big ? 34 : 24, weight: .bold)
                    .foregroundStyle(Theme.foreground)
            case .cloze:
                Text(Self.blanked(item.word.sentence ?? "", word: item.word.headword))
                    .scaledFont(size: big ? 28 : 22, weight: .semibold)
                    .foregroundStyle(Theme.foreground)
                    .taiwanGlyphs()
            case .order:
                if let t = word?.exampleTranslation, !ReaderLanguage.shown(t).isEmpty {
                    Text(ReaderLanguage.shown(t))
                        .scaledFont(size: big ? 22 : 17, weight: .semibold)
                        .foregroundStyle(Theme.foreground)
                }
            case .tone:
                // The characters are below; the meaning above only places the word.
                Text(item.word.meaning)
                    .scaledFont(size: 20, weight: .semibold)
                    .foregroundStyle(Theme.muted)
            case .listenMeaning, .listenWord:
                EmptyView()
            }
        }
        .multilineTextAlignment(big ? .center : .leading)
        .fixedSize(horizontal: false, vertical: true)
    }

    /// The sentence with the word's place left open.
    static func blanked(_ sentence: String, word: String) -> String {
        sentence.replacingOccurrences(of: word, with: String(repeating: "＿", count: max(2, word.count)))
    }

    @ViewBuilder private var answerArea: some View {
        switch item.kind {
        case .meaningToWord, .cloze:
            ChoiceGrid(choices: model.choices[item.id] ?? [], chinese: true, sounds: true) { model.choose($0) }
        case .listenWord:
            // Not here: hearing each answer would match the sound without knowing the word.
            ChoiceGrid(choices: model.choices[item.id] ?? [], chinese: true, sounds: false) { model.choose($0) }
        case .listenMeaning:
            ChoiceGrid(choices: model.choices[item.id] ?? [], chinese: false, sounds: false) { model.choose($0) }
        case .tone:
            toneArea
        case .say:
            SayArea(model: model, item: item)
        case .sayInHead:
            inHeadArea
        case .order:
            orderArea
        case .write:
            WriteWordArea(word: item.word.headword, dictation: dictating) { stars in model.answerWritten(stars) }
            if !model.dictation {
                Button(L("今は書けない")) { model.goNoWrite() }
                    .scaledFont(size: 14, weight: .semibold)
                    .foregroundStyle(Theme.primaryInk)
                    .frame(maxWidth: .infinity)
                    .accessibilityIdentifier("bookquiz.nowrite")
            }
        }
    }

    // MARK: Tones

    private var toneArea: some View {
        let chars = Array(item.word.headword)
        let want = Tones.of(zhuyin: item.word.zhuyin)
        return VStack(spacing: 14) {
            HStack(spacing: 16) {
                ForEach(Array(chars.prefix(want.count).enumerated()), id: \.offset) { i, ch in
                    let chosen = tones.indices.contains(i) ? tones[i] : nil
                    VStack(spacing: 6) {
                        Text(String(ch))
                            .font(.system(size: 44, weight: .medium))
                            .foregroundStyle(Theme.foreground)
                            .taiwanGlyphs()
                        Text(chosen.map(Self.toneName) ?? "?")
                            .scaledFont(size: 12, weight: .bold)
                            .foregroundStyle(chosen == nil ? Theme.muted : Theme.primaryInk)
                            .frame(minWidth: 52, minHeight: 24)
                            .background(chosen == nil ? Theme.surface2 : Theme.inset,
                                        in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                    }
                }
            }
            .frame(maxWidth: .infinity)
            HStack(spacing: 8) {
                ForEach([1, 2, 3, 4, 0], id: \.self) { t in
                    Button { pickTone(t) } label: {
                        VStack(spacing: 3) {
                            Text(Tones.marks[t]).font(.system(size: 18, weight: .bold))
                            Text(Self.toneName(t)).scaledFont(size: 10.5, weight: .semibold).lineLimit(1).minimumScaleFactor(0.7)
                        }
                        .foregroundStyle(Theme.foreground)
                        .frame(maxWidth: .infinity, minHeight: 58)
                        .background(Theme.card, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                        .overlay {
                            RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Theme.border, lineWidth: 1)
                        }
                    }
                    .buttonStyle(PressableStyle(scale: 0.96))
                    .accessibilityIdentifier("bookquiz.tone.\(t)")
                }
            }
        }
    }

    static func toneName(_ t: Int) -> String {
        t == 0 ? L("軽声") : L("\(t)声")
    }

    private func pickTone(_ t: Int) {
        guard let i = tones.firstIndex(where: { $0 == nil }) else { return }
        Haptics.selection()
        tones[i] = t
        if !tones.contains(where: { $0 == nil }) { model.answerTones(tones.compactMap { $0 }) }
    }

    // MARK: In the head

    @ViewBuilder private var inHeadArea: some View {
        if revealed {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 12) {
                    ZhuyinWordView(headword: item.word.headword, zhuyin: item.word.zhuyin, size: 34, color: Theme.foreground,
                                   readingColor: Theme.muted, pinyin: word?.pinyin, language: "zh-TW")
                    SpeakerButton(text: item.word.headword, size: 36)
                }
                HStack(spacing: 10) {
                    BookQuizButton(title: L("言えなかった"), primary: false) { model.selfGrade(false) }
                    BookQuizButton(title: L("言えた"), primary: true) { model.selfGrade(true) }
                }
            }
            .onAppear { speak() }
        } else {
            VStack(spacing: 10) {
                Text(L("中国語で心の中で言ってみてから、めくって確かめます。"))
                    .scaledFont(size: 14)
                    .foregroundStyle(Theme.muted)
                    .fixedSize(horizontal: false, vertical: true)
                BookQuizButton(title: L("めくる"), primary: true) {
                    withAnimation(.easeInOut(duration: 0.3)) { revealed = true }
                }
                .accessibilityIdentifier("bookquiz.flip")
            }
        }
    }

    // MARK: Order

    private var orderArea: some View {
        let pieces = model.choices[item.id] ?? []
        let left = remaining(pieces)
        return VStack(alignment: .leading, spacing: 14) {
            FlowRow(spacing: 6) {
                ForEach(Array(order.enumerated()), id: \.offset) { i, p in
                    Button { order.remove(at: i) } label: { piece(p, filled: true) }
                        .buttonStyle(.plain)
                }
            }
            .frame(minHeight: 46, alignment: .topLeading)
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.surface2, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            FlowRow(spacing: 6) {
                ForEach(Array(left.enumerated()), id: \.offset) { _, p in
                    Button {
                        Haptics.selection()
                        order.append(p)
                        if remaining(pieces).isEmpty { model.answerOrder(order) }
                    } label: { piece(p, filled: false) }
                        .buttonStyle(.plain)
                }
            }
        }
    }

    /// The pieces not placed yet (a piece that appears twice is placed twice).
    private func remaining(_ pieces: [String]) -> [String] {
        var left = pieces
        for p in order { if let i = left.firstIndex(of: p) { left.remove(at: i) } }
        return left
    }

    private func piece(_ text: String, filled: Bool) -> some View {
        Text(text)
            .font(.system(size: 19, weight: .medium))
            .foregroundStyle(filled ? Theme.primaryInk : Theme.foreground)
            .taiwanGlyphs()
            .padding(.horizontal, 12)
            .frame(minHeight: 40)
            .background(filled ? Theme.inset : Theme.card, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Theme.border, lineWidth: filled ? 0 : 1)
            }
    }
}

/// A full-width answer button (言えた / めくる …).
private struct BookQuizButton: View {
    let title: String
    let primary: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .scaledFont(size: 16, weight: .semibold)
                .foregroundStyle(primary ? .white : Theme.foreground)
                .frame(maxWidth: .infinity, minHeight: 50)
                .background(primary ? Theme.primary : Theme.surface2, in: Capsule())
        }
        .buttonStyle(PressableStyle(scale: 0.98))
    }
}

/// Four answers in two rows. Chinese answers carry their sound (a small speaker at their end), unless hearing them would
/// give the answer away.
private struct ChoiceGrid: View {
    let choices: [String]
    /// Characters (large) or meanings.
    let chinese: Bool
    let sounds: Bool
    let onPick: (String) -> Void

    var body: some View {
        LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
            ForEach(choices, id: \.self) { c in
                Button { onPick(c) } label: {
                    Text(c)
                        .font(chinese ? .system(size: 24, weight: .medium) : .system(size: 16, weight: .semibold))
                        .foregroundStyle(Theme.foreground)
                        .taiwanGlyphs(chinese)
                        .lineLimit(2)
                        .minimumScaleFactor(0.6)
                        .multilineTextAlignment(.center)
                        .padding(.leading, 8)
                        .padding(.trailing, sounds ? 42 : 8)
                        .frame(maxWidth: .infinity, minHeight: 66)
                        .background(Theme.card, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                        .overlay {
                            RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(Theme.border, lineWidth: 1)
                        }
                        .shadow(color: .black.opacity(0.04), radius: 6, y: 2)
                        .contentShape(.rect(cornerRadius: 18))
                }
                .buttonStyle(PressableStyle(scale: 0.97))
                .overlay(alignment: .trailing) {
                    if sounds { SpeakerButton(text: c, size: 34).padding(.trailing, 6) }
                }
                .accessibilityIdentifier("bookquiz.choice")
            }
        }
    }
}

/// 中国語で言ってみよう: the microphone, the voice's line, and 今は話せない.
private struct SayArea: View {
    let model: BookQuizModel
    let item: BookQuizItem
    @Environment(DexStore.self) private var dex
    @State private var denied = false

    var body: some View {
        VStack(spacing: 12) {
            if retrying {
                // もう一度: what was off and how to say it (the pass line's badge).
                SpokenGateLine(turn: model.speech)
                    .padding(.bottom, 4)
            }
            Button { Task { await listen() } } label: {
                Image(systemName: model.speech.state == .listening ? "waveform" : "mic.fill")
                    .font(.system(size: 24, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 72, height: 72)
                    .background(model.speech.state == .listening ? Theme.destructive : Theme.primary, in: Circle())
                    .symbolEffect(.variableColor.iterative, isActive: model.speech.state == .listening)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(L("話す"))
            .accessibilityIdentifier("bookquiz.mic")
            Capsule()
                .fill(Theme.primary)
                .frame(width: 40 + 160 * model.speech.level, height: 3)
                .animation(.easeOut(duration: 0.1), value: model.speech.level)
                .opacity(model.speech.state == .listening ? 1 : 0)
            Text(status)
                .scaledFont(size: 13, weight: .semibold)
                .foregroundStyle(Theme.muted)
                .multilineTextAlignment(.center)
            Button(L("今は話せない")) { model.goSilent() }
                .scaledFont(size: 14, weight: .semibold)
                .foregroundStyle(Theme.primaryInk)
                .accessibilityIdentifier("bookquiz.silent")
        }
        .frame(maxWidth: .infinity)
        .animation(.easeOut(duration: 0.25), value: model.speech.check)
        .onChange(of: model.speech.state) { _, s in
            if case .heard(let text) = s { model.answerSpoken(text) }
        }
        .task(id: item.id) {
            // A new question: its tries start again, and the word's reading and native band are readied now.
            let w = dex.current(item.word.stickerId)?.word
            model.speech.prepare(item.word.headword, zhuyin: w?.readingZhuyin ?? item.word.zhuyin, pinyin: w?.pinyin)
        }
    }

    /// Heard, not a pass, and still asking: もう一度.
    private var retrying: Bool {
        guard model.phase == .asking, case .heard = model.speech.state else { return false }
        if let step = model.speech.gateStep { if case .again = step { return true } else { return false } }
        return model.speech.misses > 0
    }

    private var status: String {
        if denied { return L("マイクと音声認識を許可すると、声で答えられます。") }
        switch model.speech.state {
        case .listening: return L("聞いています…")
        case .judging: return L("聞き取っています…")
        case .failed: return L("聞き取れませんでした。もう一度押してください。")
        case .heard: return retrying ? L("もう一度言ってみましょう") : L("押してから、中国語で言ってください")
        default: return L("押してから、中国語で言ってください")
        }
    }

    private func listen() async {
        if model.speech.state == .listening {
            // Pressed again while listening: the learner has finished saying it.
            model.speech.end()
            return
        }
        guard model.speech.state != .judging else { return }
        guard await model.speech.authorize() else {
            denied = true
            return
        }
        let w = dex.current(item.word.stickerId)?.word
        model.speech.listen(expected: item.word.headword, seconds: 5, zhuyin: w?.readingZhuyin ?? item.word.zhuyin,
                            pinyin: w?.pinyin)
    }
}


/// After answering: the word's picture (or its characters), the word as the app writes it with its sound, its meaning,
/// right or wrong, the memory it now has, and the button to go on — at the bottom, like the answers were.
private struct BookQuizResult: View {
    let item: BookQuizItem
    let outcome: BookQuizModel.Outcome
    let last: Bool
    /// 聽寫の練習: not graded, so no memory line.
    var practice = false
    /// A word said: the pass line's badge above the word.
    var speech: SpokenTurn? = nil
    let onNext: () -> Void

    @Environment(DexStore.self) private var dex

    var body: some View {
        let w = dex.current(item.word.stickerId)?.word
        VStack(spacing: 14) {
            WordPictureStage(headword: item.word.headword, revealsWord: true)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            VStack(alignment: .leading, spacing: 12) {
                if let speech { SpokenGateLine(turn: speech) }
                HStack(alignment: .center, spacing: 10) {
                    ZhuyinWordView(headword: item.word.headword, zhuyin: item.word.zhuyin, size: 36, color: Theme.foreground,
                                   readingColor: Theme.muted, pinyin: w?.pinyin, language: "zh-TW")
                    SpeakerButton(text: item.word.headword, size: 36)
                    Spacer(minLength: 8)
                    Text(item.word.meaning)
                        .scaledFont(size: 17, weight: .semibold)
                        .foregroundStyle(Theme.foreground)
                        .lineLimit(2)
                        .multilineTextAlignment(.trailing)
                }
                HStack {
                    Label(outcome.correct ? L("正解") : L("あとでもう一度"),
                          systemImage: outcome.correct ? "checkmark.circle.fill" : "arrow.uturn.backward.circle.fill")
                        .foregroundStyle(outcome.correct ? Theme.ok : Theme.destructive)
                        .fontWeight(.bold)
                    Spacer(minLength: 8)
                    Text(detail)
                        .foregroundStyle(Theme.muted)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                }
                .scaledFont(size: 13.5, weight: .medium)
                .padding(.horizontal, 14)
                .frame(minHeight: 42)
                .background(Theme.card, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .overlay { RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Theme.border, lineWidth: 1) }
                if outcome.unsaved {
                    Text(L("保存できませんでした。この語はあとでもう一度出ます。"))
                        .scaledFont(size: 12)
                        .foregroundStyle(Theme.muted)
                }
                Button(action: onNext) {
                    Text(last ? L("結果を見る") : L("次の問題へ"))
                        .scaledFont(size: 16, weight: .semibold)
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity, minHeight: 52)
                        .background(Theme.primary, in: Capsule())
                }
                .buttonStyle(PressableStyle(scale: 0.98))
                .accessibilityIdentifier("bookquiz.next")
            }
            .fixedSize(horizontal: false, vertical: true)
        }
        .onAppear { if !outcome.correct { SoundService.shared.speak(item.word.headword) } }
    }

    private var detail: String {
        if practice { return outcome.correct ? L("書けました") : L("もう一度練習しましょう") }
        if !outcome.correct { return L("3問あとに段\(item.stage.easier.rawValue)で") }
        let mem = outcome.memoryBefore.map { L("記憶 \($0)% → 100%") } ?? L("記憶 100%")
        guard let d = outcome.nextDays else { return mem }
        return mem + (L10n.lang == "ja" ? " ・ " : " · ") + L("次は\(d)日後")
    }
}

/// The round's end: how many were right, each word with its stage, and one more round.
private struct BookQuizSummary: View {
    let model: BookQuizModel
    let onAgain: () -> Void
    let onClose: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(L("\(model.total)問中 \(model.correctCount)問 正解"))
                .scaledFont(size: 24, weight: .bold)
                .foregroundStyle(Theme.foreground)
                .padding(.top, 12)
            ScrollView {
                VStack(spacing: 0) {
                    ForEach(Array(model.results.enumerated()), id: \.offset) { i, r in
                        HStack(spacing: 12) {
                            Image(systemName: r.correct ? "checkmark.circle.fill" : "arrow.uturn.backward.circle.fill")
                                .foregroundStyle(r.correct ? Theme.ok : Theme.destructive)
                            Text(r.item.word.headword)
                                .font(.system(size: 19, weight: .medium))
                                .foregroundStyle(Theme.foreground)
                                .taiwanGlyphs()
                            Text(r.item.word.meaning)
                                .scaledFont(size: 13)
                                .foregroundStyle(Theme.muted)
                                .lineLimit(1)
                            Spacer(minLength: 8)
                            StageChip(stage: r.item.stage)
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)
                        if i + 1 < model.results.count { Divider().padding(.leading, 14) }
                    }
                }
                .background(Theme.card, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                .overlay { RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(Theme.border, lineWidth: 1) }
            }
            .scrollIndicators(.hidden)
            HStack(spacing: 10) {
                Button(action: onClose) {
                    Text(L("閉じる"))
                        .scaledFont(size: 16, weight: .semibold)
                        .foregroundStyle(Theme.foreground)
                        .frame(maxWidth: .infinity, minHeight: 50)
                        .background(Theme.surface2, in: Capsule())
                }
                .buttonStyle(.plain)
                Button(action: onAgain) {
                    Text(L("もう10問"))
                        .scaledFont(size: 16, weight: .semibold)
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity, minHeight: 50)
                        .background(Theme.primary, in: Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("bookquiz.again")
            }
            .padding(.bottom, 12)
        }
        .padding(.horizontal, 20)
        .frame(maxWidth: 600)
        .frame(maxWidth: .infinity)
    }
}

/// 聽寫の日 inside 聽寫の練習 (owner 2026-12-06: the row on the wordbook page went; 聽寫 is to sit with 予習・復習): on or
/// off, and the day. The day before it (and the day itself) 聽寫の練習 is the button to press, and new words are brought
/// forward for it.
struct DictationDaySheet: View {
    let bookId: String

    @Environment(BookStore.self) private var store
    @Environment(AppRouter.self) private var router
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let book = store.book(bookId)
        NavigationStack {
            Form {
                Section {
                    Toggle(isOn: Binding(get: { book?.examDay != nil }, set: { on in
                        let day = on ? Book.dayString(Self.defaultDay()) : nil
                        Task { if let m = await store.update(bookId, examDay: .some(day)) { router.showNotice(m) } }
                    })) {
                        Label(L("聽寫の日"), systemImage: "calendar")
                    }
                    .accessibilityIdentifier("dictation.dayOn")
                    if let day = book?.examDate {
                        DatePicker(L("日付"), selection: Binding(get: { day }, set: { d in
                            Task { if let m = await store.update(bookId, examDay: .some(Book.dayString(d))) { router.showNotice(m) } }
                        }), in: Calendar.current.startOfDay(for: Date())..., displayedComponents: .date)
                        .environment(\.timeZone, TimeZone(identifier: "Asia/Taipei") ?? .current)
                    }
                } footer: {
                    Text(L("聽寫の前の日と当日は、聽寫の練習が先に出ます。"))
                }
            }
            .navigationTitle(L("聽寫の日"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(L("完了")) { dismiss() }
                }
            }
        }
        .presentationDetents([.medium])
        .presentationDragIndicator(.visible)
    }

    /// A week from today (a lesson takes about a week in a regular class: owner 2026-11-29).
    static func defaultDay() -> Date {
        Calendar.current.date(byAdding: .day, value: 7, to: Date()) ?? Date()
    }
}
