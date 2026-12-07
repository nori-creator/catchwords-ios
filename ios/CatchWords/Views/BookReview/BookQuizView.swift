import SwiftUI

/// The wordbook review's round (③, owner 2026-11-29: B 撮った頁で). Dark like the scan: the page close up on top, the
/// question below it. Its form follows the word's stage (段1–5, each with its colour).
struct BookQuizView: View {
    @State var model: BookQuizModel
    /// The book's title, or 「すべての単語帳」.
    let title: String
    let onClose: () -> Void

    @Environment(DexStore.self) private var dex
    @Environment(BookStore.self) private var books
    /// 聽寫の日 (owner 2026-12-06: 「ティンシェの中で、日にちを設定できるようにしておいて」), opened from 聽寫の練習's top bar.
    @State private var settingDay = false

    private static let ink = Color(hex: 0xEAF2FF)
    private static let sub = Color.white.opacity(0.6)

    var body: some View {
        ZStack {
            Color(hex: 0x0B1220).ignoresSafeArea()
            VStack(spacing: 0) {
                topBar
                switch model.phase {
                case .loading:
                    ProgressView().tint(.white).frame(maxHeight: .infinity)
                case .empty(let reason):
                    emptyView(reason)
                case .asking, .answered:
                    question
                case .finished:
                    BookQuizSummary(model: model, onAgain: { Task { await model.again() } }, onClose: onClose)
                }
            }
        }
        .environment(\.colorScheme, .dark)
        .statusBarTone(.light, covering: true)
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
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 36, height: 36)
                    .background(.white.opacity(0.12), in: Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(L("閉じる"))
            .accessibilityIdentifier("bookquiz.close")
            if model.total > 0 && model.phase != .finished {
                HStack(spacing: 4) {
                    ForEach(0..<model.total, id: \.self) { i in
                        Capsule()
                            .fill(segmentColor(i))
                            .frame(height: 3)
                    }
                }
                Text(verbatim: "\(min(model.index + 1, model.total)) / \(model.total)")
                    .font(.system(size: 13, weight: .semibold).monospacedDigit())
                    .foregroundStyle(Self.sub)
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
            .foregroundStyle(.white)
            .padding(.horizontal, day == nil ? 0 : 10)
            .frame(minWidth: 36, minHeight: 36)
            .background(.white.opacity(0.12), in: Capsule())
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
        if i < model.results.count { return model.results[i].correct ? Theme.primaryBright : Color(hex: 0xFF7A70) }
        if i == model.index { return .white.opacity(0.85) }
        return .white.opacity(0.18)
    }

    // MARK: Question

    @ViewBuilder private var question: some View {
        if let item = model.current {
            GeometryReader { g in
                questionBody(item, tall: g.size.height > 700)
            }
        }
    }

    /// A short screen (iPhone SE) writes without the page above the pad.
    private func questionBody(_ item: BookQuizItem, tall: Bool) -> some View {
        let writing = item.kind == .write
        let stageHeight: CGFloat = writing ? (tall ? 150 : 0) : (tall ? 250 : 190)
        return VStack(spacing: 0) {
                caption(item)
                    .padding(.horizontal, 20)
                    .padding(.top, 4)
                if stageHeight > 0 {
                    BookQuizStage(model: model, height: stageHeight)
                        .padding(.horizontal, 14)
                        .padding(.top, 8)
                }
                Group {
                    if model.phase == .answered, let outcome = model.outcome {
                        VStack(spacing: 14) {
                            // The pass line's badge on the word said (2026-12-07): 合格 and the score, or 不正解 with
                            // what was off and how to say it.
                            if item.kind == .say {
                                SpokenGateLine(turn: model.speech)
                            }
                            BookQuizResult(item: item, outcome: outcome, last: model.index + 1 >= model.total,
                                           practice: model.dictation) { model.next() }
                        }
                    } else {
                        BookQuizAsk(model: model, item: item)
                    }
                }
                .padding(.horizontal, 18)
                .padding(.top, 18)
                .frame(maxHeight: .infinity, alignment: .top)
                .id(item.id + (model.phase == .answered ? "-a" : "-q"))
                .transition(.opacity)
            }
            .environment(\.writingPadSide, tall ? 300 : 236)
            .animation(.easeInOut(duration: 0.25), value: model.phase)
    }

    /// The book the word is from, and when its page was taken.
    private func caption(_ item: BookQuizItem) -> some View {
        let book = books.books.first { $0.stickerIds.contains(item.word.stickerId) }
        let page = PageStore.shared.page(for: item.word.stickerId)
        return HStack {
            Text(book?.title ?? title).lineLimit(1)
            Spacer(minLength: 8)
            if let page {
                Text(L("撮った頁・\(Self.day(page.createdAt))")).lineLimit(1)
            }
        }
        .scaledFont(size: 12, weight: .semibold)
        .foregroundStyle(Self.sub)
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
                .foregroundStyle(Theme.primaryBright)
            Text(reason)
                .scaledFont(size: 17, weight: .semibold)
                .foregroundStyle(Self.ink)
                .multilineTextAlignment(.center)
            Button(action: onClose) {
                Text(L("閉じる"))
                    .scaledFont(size: 16, weight: .semibold)
                    .foregroundStyle(Color(hex: 0x0B1220))
                    .frame(maxWidth: .infinity, minHeight: 50)
                    .background(.white, in: Capsule())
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
        .foregroundStyle(.white.opacity(0.85))
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .background(.white.opacity(0.1), in: Capsule())
    }
}

/// The question: what to do, the stage, the prompt and the way to answer.
private struct BookQuizAsk: View {
    let model: BookQuizModel
    let item: BookQuizItem

    @Environment(DexStore.self) private var dex
    @State private var revealed = false
    @State private var tones: [Int?] = []
    @State private var order: [String] = []

    private var word: Word? { dex.current(item.word.stickerId)?.word }

    /// Written from the sound alone: 聽寫の練習, or a word whose every character has reached 聽寫.
    private var dictating: Bool {
        item.kind == .write && (model.dictation || WritingLevels.level(word: item.word.headword) == .dictation)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(dictating ? L("聞いて書こう（聽寫）") : item.kind.ask)
                        .scaledFont(size: 13, weight: .semibold)
                        .foregroundStyle(.white.opacity(0.6))
                    prompt
                }
                Spacer(minLength: 8)
                StageChip(stage: item.stage)
            }
            answerArea
        }
        .onAppear {
            if item.kind == .listenMeaning || item.kind == .listenWord { speak() }
            tones = Array(repeating: nil, count: Tones.of(zhuyin: item.word.zhuyin).count)
            order = []
        }
    }

    private func speak() { SoundService.shared.speak(item.word.headword) }

    @ViewBuilder private var prompt: some View {
        switch item.kind {
        case .write where dictating:
            Text(L("\(item.word.headword.count)字"))
                .scaledFont(size: 20, weight: .bold)
                .foregroundStyle(.white.opacity(0.55))
        case .meaningToWord, .say, .sayInHead, .write:
            Text(item.word.meaning)
                .scaledFont(size: 24, weight: .bold)
                .foregroundStyle(.white)
                .fixedSize(horizontal: false, vertical: true)
        case .cloze:
            Text(Self.blanked(item.word.sentence ?? "", word: item.word.headword))
                .scaledFont(size: 22, weight: .semibold)
                .foregroundStyle(.white)
                .fixedSize(horizontal: false, vertical: true)
        case .order:
            if let t = word?.exampleTranslation, !ReaderLanguage.shown(t).isEmpty {
                Text(ReaderLanguage.shown(t))
                    .scaledFont(size: 17, weight: .semibold)
                    .foregroundStyle(.white)
                    .fixedSize(horizontal: false, vertical: true)
            }
        case .listenMeaning, .listenWord, .tone:
            EmptyView()
        }
    }

    /// The sentence with the word's place left open.
    static func blanked(_ sentence: String, word: String) -> String {
        sentence.replacingOccurrences(of: word, with: String(repeating: "＿", count: max(2, word.count)))
    }

    @ViewBuilder private var answerArea: some View {
        switch item.kind {
        case .meaningToWord, .cloze, .listenWord:
            if item.kind == .listenWord { listenRow }
            ChoiceGrid(choices: model.choices[item.id] ?? [], big: true) { model.choose($0) }
        case .listenMeaning:
            listenRow
            ChoiceGrid(choices: model.choices[item.id] ?? [], big: false) { model.choose($0) }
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
                    .foregroundStyle(Theme.primaryBright)
                    .frame(maxWidth: .infinity)
                    .accessibilityIdentifier("bookquiz.nowrite")
            }
        }
    }

    private var listenRow: some View {
        HStack(spacing: 12) {
            Button(action: speak) {
                Image(systemName: "speaker.wave.2.fill")
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 56, height: 56)
                    .background(Theme.primary, in: Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(L("もう一度聞く"))
            .accessibilityIdentifier("bookquiz.listen")
            Text(L("もう一度聞く"))
                .scaledFont(size: 13, weight: .semibold)
                .foregroundStyle(.white.opacity(0.6))
        }
    }

    // MARK: Tones

    private var toneArea: some View {
        let chars = Array(item.word.headword)
        let want = Tones.of(zhuyin: item.word.zhuyin)
        return VStack(spacing: 14) {
            HStack(spacing: 16) {
                ForEach(Array(chars.prefix(want.count).enumerated()), id: \.offset) { i, ch in
                    VStack(spacing: 6) {
                        Text(String(ch))
                            .font(.system(size: 44, weight: .medium))
                            .foregroundStyle(.white)
                        Text(tones.indices.contains(i) && tones[i] != nil ? Self.toneName(tones[i]!) : "?")
                            .scaledFont(size: 12, weight: .bold)
                            .foregroundStyle(.white.opacity(0.85))
                            .frame(minWidth: 52, minHeight: 24)
                            .background(.white.opacity(tones.indices.contains(i) && tones[i] != nil ? 0.22 : 0.08),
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
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity, minHeight: 58)
                        .background(.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    }
                    .buttonStyle(.plain)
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
                    ZhuyinWordView(headword: item.word.headword, zhuyin: item.word.zhuyin, size: 34, color: .white,
                                   readingColor: .white.opacity(0.7), pinyin: word?.pinyin, language: "zh-TW")
                    Button(action: speak) {
                        Image(systemName: "speaker.wave.2.fill").foregroundStyle(Theme.primaryBright)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(L("発音を聞く"))
                }
                HStack(spacing: 10) {
                    gradeButton(L("言えなかった"), primary: false) { model.selfGrade(false) }
                    gradeButton(L("言えた"), primary: true) { model.selfGrade(true) }
                }
            }
            .onAppear { speak() }
        } else {
            VStack(spacing: 10) {
                Text(L("中国語で心の中で言ってみてから、めくって確かめます。"))
                    .scaledFont(size: 14)
                    .foregroundStyle(.white.opacity(0.65))
                    .fixedSize(horizontal: false, vertical: true)
                gradeButton(L("めくる"), primary: true) {
                    withAnimation(.easeInOut(duration: 0.3)) { revealed = true }
                }
                .accessibilityIdentifier("bookquiz.flip")
            }
        }
    }

    private func gradeButton(_ title: String, primary: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .scaledFont(size: 16, weight: .semibold)
                .foregroundStyle(primary ? Color(hex: 0x0B1220) : .white)
                .frame(maxWidth: .infinity, minHeight: 50)
                .background(primary ? Color.white : Color.white.opacity(0.12), in: Capsule())
        }
        .buttonStyle(.plain)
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
            .background(.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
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
            .foregroundStyle(.white)
            .padding(.horizontal, 12)
            .frame(minHeight: 40)
            .background(.white.opacity(filled ? 0.2 : 0.1), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }
}

/// Four answers in two rows.
private struct ChoiceGrid: View {
    let choices: [String]
    /// Characters (big) or meanings.
    let big: Bool
    let onPick: (String) -> Void

    var body: some View {
        LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
            ForEach(choices, id: \.self) { c in
                Button { onPick(c) } label: {
                    Text(c)
                        .font(big ? .system(size: 24, weight: .medium) : .system(size: 16, weight: .semibold))
                        .foregroundStyle(.white)
                        .lineLimit(2)
                        .minimumScaleFactor(0.6)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 8)
                        .frame(maxWidth: .infinity, minHeight: 62)
                        .background(.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                        .overlay {
                            RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(.white.opacity(0.08), lineWidth: 0.5)
                        }
                        .contentShape(.rect(cornerRadius: 16))
                }
                .buttonStyle(.plain)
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
                    .background(model.speech.state == .listening ? Color(hex: 0xD9572B) : Theme.primary, in: Circle())
                    .symbolEffect(.variableColor.iterative, isActive: model.speech.state == .listening)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(L("話す"))
            .accessibilityIdentifier("bookquiz.mic")
            Capsule()
                .fill(Theme.primaryBright)
                .frame(width: 40 + 160 * model.speech.level, height: 3)
                .animation(.easeOut(duration: 0.1), value: model.speech.level)
                .opacity(model.speech.state == .listening ? 1 : 0)
            Text(status)
                .scaledFont(size: 13, weight: .semibold)
                .foregroundStyle(.white.opacity(0.6))
                .multilineTextAlignment(.center)
            Button(L("今は話せない")) { model.goSilent() }
                .scaledFont(size: 14, weight: .semibold)
                .foregroundStyle(Theme.primaryBright)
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

/// After answering: the word as the app writes it, its meaning, right or wrong, and the memory it now has.
private struct BookQuizResult: View {
    let item: BookQuizItem
    let outcome: BookQuizModel.Outcome
    let last: Bool
    /// 聽寫の練習: not graded, so no memory line.
    var practice = false
    let onNext: () -> Void

    @Environment(DexStore.self) private var dex

    var body: some View {
        let w = dex.current(item.word.stickerId)?.word
        VStack(alignment: .leading, spacing: 14) {
            // The word's picture after the answer (Pro, owner 2026-11-29: every word, every part of speech).
            if let p = WordPictures.shared.picture(item.word.headword) {
                WordPictureStrip(picture: p)
            }
            HStack(alignment: .bottom, spacing: 10) {
                ZhuyinWordView(headword: item.word.headword, zhuyin: item.word.zhuyin, size: 36, color: .white,
                               readingColor: .white.opacity(0.7), pinyin: w?.pinyin, language: "zh-TW")
                Button { SoundService.shared.speak(item.word.headword) } label: {
                    Image(systemName: "speaker.wave.2.fill")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(Theme.primaryBright)
                        .frame(width: 32, height: 32)
                        .background(Theme.primaryBright.opacity(0.16), in: Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(L("発音を聞く"))
                Spacer(minLength: 8)
                Text(item.word.meaning)
                    .scaledFont(size: 17, weight: .semibold)
                    .foregroundStyle(.white)
                    .lineLimit(2)
                    .multilineTextAlignment(.trailing)
            }
            HStack {
                Text(outcome.correct ? L("正解") : L("あとでもう一度"))
                    .foregroundStyle(outcome.correct ? Theme.primaryBright : Color(hex: 0xFF7A70))
                    .fontWeight(.bold)
                Spacer(minLength: 8)
                Text(detail)
                    .foregroundStyle(.white.opacity(0.75))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .scaledFont(size: 13.5, weight: .medium)
            .padding(.horizontal, 14)
            .frame(minHeight: 40)
            .background(.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            if outcome.unsaved {
                Text(L("保存できませんでした。この語はあとでもう一度出ます。"))
                    .scaledFont(size: 12)
                    .foregroundStyle(.white.opacity(0.6))
            }
            Button(action: onNext) {
                Text(last ? L("結果を見る") : L("次の問題へ"))
                    .scaledFont(size: 16, weight: .semibold)
                    .foregroundStyle(Color(hex: 0x0B1220))
                    .frame(maxWidth: .infinity, minHeight: 50)
                    .background(.white, in: Capsule())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("bookquiz.next")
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
                .foregroundStyle(.white)
                .padding(.top, 12)
            ScrollView {
                VStack(spacing: 0) {
                    ForEach(Array(model.results.enumerated()), id: \.offset) { _, r in
                        HStack(spacing: 12) {
                            Image(systemName: r.correct ? "checkmark.circle.fill" : "arrow.uturn.backward.circle.fill")
                                .foregroundStyle(r.correct ? Theme.primaryBright : Color(hex: 0xFF7A70))
                            Text(r.item.word.headword)
                                .font(.system(size: 19, weight: .medium))
                                .foregroundStyle(.white)
                            Text(r.item.word.meaning)
                                .scaledFont(size: 13)
                                .foregroundStyle(.white.opacity(0.6))
                                .lineLimit(1)
                            Spacer(minLength: 8)
                            StageChip(stage: r.item.stage)
                        }
                        .padding(.vertical, 10)
                        Divider().overlay(.white.opacity(0.08))
                    }
                }
            }
            HStack(spacing: 10) {
                Button(action: onClose) {
                    Text(L("閉じる"))
                        .scaledFont(size: 16, weight: .semibold)
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity, minHeight: 50)
                        .background(.white.opacity(0.12), in: Capsule())
                }
                .buttonStyle(.plain)
                Button(action: onAgain) {
                    Text(L("もう10問"))
                        .scaledFont(size: 16, weight: .semibold)
                        .foregroundStyle(Color(hex: 0x0B1220))
                        .frame(maxWidth: .infinity, minHeight: 50)
                        .background(.white, in: Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("bookquiz.again")
            }
            .padding(.bottom, 12)
        }
        .padding(.horizontal, 20)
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
