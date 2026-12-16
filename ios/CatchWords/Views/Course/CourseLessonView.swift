import SwiftUI

/// One lesson of the course: its steps one under another (単語 → 文法 → 本文 → 作文 → 課のテスト), each passed, open,
/// locked or still being made, and the way into each (owner 2026-12-10). The look is the app's own: white cards on the
/// app's ground, the app's blue for what is open, a check for what is passed.
struct CourseLessonView: View {
    let place: CoursePlace
    @Environment(\.dismiss) private var dismiss
    @State private var store = CourseStore.shared
    @State private var path: [CourseStep] = []

    private var lesson: CourseLesson? { store.lesson(place) }

    var body: some View {
        NavigationStack(path: $path) {
            ZStack {
                AppBackground()
                if let lesson {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 18) {
                            header(lesson)
                            steps(lesson)
                        }
                        .frame(maxWidth: 640)
                        .padding(.horizontal, 16)
                        .padding(.bottom, 40)
                        .frame(maxWidth: .infinity)
                    }
                }
            }
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button { dismiss() } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 13, weight: .bold))
                            .foregroundStyle(Theme.muted)
                            .frame(width: 32, height: 32)
                            .background(Circle().fill(Theme.surface2))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(L("閉じる"))
                }
            }
            .navigationBarTitleDisplayMode(.inline)
            .navigationDestination(for: CourseStep.self) { step in
                switch step {
                case .words: CourseWordsStepView(place: place)
                case .grammar: CourseGrammarStepView(place: place)
                default: EmptyView()
                }
            }
        }
    }

    private func header(_ lesson: CourseLesson) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(verbatim: "\(CourseStore.volumeTitle(level: place.level, part: place.part)) · \(CourseSection.lessonName(place.lesson))")
                .scaledFont(size: 13, weight: .bold)
                .foregroundStyle(Theme.muted)
                .taiwanGlyphs()
            Text(CourseSection.title(lesson))  // lang-ok: the textbook's own title (the language learned)
                .scaledFont(size: 30, weight: .heavy)
                .foregroundStyle(Theme.foreground)
                .fixedSize(horizontal: false, vertical: true)
                .taiwanGlyphs()
            if !lesson.topic.isEmpty {
                Text(lesson.topic)  // lang-ok: written in the owner's language when the page was read
                    .scaledFont(size: 15)
                    .foregroundStyle(Theme.muted)
            }
        }
        .padding(.top, 4)
    }

    /// The steps as a path: a thin line joins their circles, blue up to where the learner is.
    private func steps(_ lesson: CourseLesson) -> some View {
        let progress = store.progress
        let steps = lesson.steps
        return VStack(spacing: 0) {
            ForEach(Array(steps.enumerated()), id: \.element) { i, step in
                stepRow(step, lesson: lesson, progress: progress, last: i == steps.count - 1)
            }
        }
    }

    private enum StepState { case passed, open, locked, studied, soon }

    private func state(_ step: CourseStep, _ lesson: CourseLesson, _ progress: CourseProgress) -> StepState {
        guard CourseStore.built.contains(step) else { return .soon }
        if progress.hasPassed(step, at: place) { return .passed }
        guard progress.isOpen(step, in: lesson) else { return .locked }
        return progress.holdsWay(step, in: lesson) ? .open : .studied
    }

    private func stepRow(_ step: CourseStep, lesson: CourseLesson, progress: CourseProgress, last: Bool) -> some View {
        let s = state(step, lesson, progress)
        let tappable = s == .passed || s == .open || s == .studied
        return HStack(alignment: .top, spacing: 14) {
            VStack(spacing: 0) {
                ZStack {
                    Circle().fill(s == .passed ? Theme.primary : (tappable ? Theme.inset : Theme.surface2))
                    Image(systemName: s == .passed ? "checkmark" : (s == .locked ? "lock.fill" : step.icon))
                        .font(.system(size: s == .passed ? 15 : 14, weight: .bold))
                        .foregroundStyle(s == .passed ? .white : (tappable ? Theme.primaryInk : Theme.muted))
                }
                .frame(width: 40, height: 40)
                if !last {
                    Rectangle()
                        .fill(s == .passed ? Theme.primary.opacity(0.5) : Theme.border)
                        .frame(width: 2)
                        .frame(maxHeight: .infinity)
                }
            }
            Button {
                guard tappable else { Haptics.warning(); return }
                SoundService.shared.pon(open: true)
                Haptics.selection()
                path.append(step)
            } label: {
                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(step.title)
                            .scaledFont(size: 18, weight: .bold)
                            .foregroundStyle(tappable ? Theme.foreground : Theme.muted)
                        Text(line(step, s, progress))
                            .scaledFont(size: 13, weight: .medium)
                            .foregroundStyle(s == .open ? Theme.primaryInk : Theme.muted)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 0)
                    if tappable {
                        Image(systemName: "chevron.right")
                            .font(.system(size: 13, weight: .bold))
                            .foregroundStyle(Theme.muted.opacity(0.7))
                    }
                }
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 22, style: .continuous).fill(Theme.card))
                .overlay {
                    if s == .open {
                        RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(Theme.primary.opacity(0.55), lineWidth: 1.5)
                    }
                }
                .shadow(color: .black.opacity(tappable ? 0.05 : 0), radius: 10, y: 3)
                .contentShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
            }
            .buttonStyle(.plain)
            .padding(.bottom, last ? 0 : 12)
            .accessibilityIdentifier("course.step.\(step.rawValue)")
        }
    }

    private func line(_ step: CourseStep, _ s: StepState, _ progress: CourseProgress) -> String {
        switch s {
        case .passed:
            if let best = progress.bestScore(step, at: place) { return L("合格 · 最高 \(best)%") }
            return L("合格")
        case .open: return L("次はここ · 小テストに合格すると次に進めます")
        case .studied: return L("学べます · 小テストは準備中")
        case .locked: return L("前の段の小テストに合格すると開きます")
        case .soon: return L("準備中")
        }
    }
}

// MARK: - 単語

/// The lesson's words: the list in the textbook's order, the wordbook's four modes on just these words, and the quiz.
struct CourseWordsStepView: View {
    let place: CoursePlace
    @Environment(BookStore.self) private var books
    @Environment(DexStore.self) private var dex
    @Environment(ProfileStore.self) private var profile
    @State private var store = CourseStore.shared
    @State private var session: StudySession?
    @State private var opening: StudyMode?
    @State private var quizOpen = false

    private var lesson: CourseLesson? { store.lesson(place) }
    private var book: Book? { lesson.flatMap { store.lessonBook($0, books: books) } }

    var body: some View {
        ZStack {
            AppBackground()
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    Text(CourseStep.words.title)
                        .scaledFont(size: 28, weight: .heavy)
                        .foregroundStyle(Theme.foreground)
                    if let book {
                        quizCard
                        modes(book)
                        wordList(book)
                    } else {
                        making
                    }
                }
                .frame(maxWidth: 640)
                .padding(.horizontal, 16)
                .padding(.bottom, 40)
                .frame(maxWidth: .infinity)
            }
        }
        .navigationBarTitleDisplayMode(.inline)
        .task {
            if book == nil { await store.makePending(books: books, dex: dex) }
            if let book {
                await dex.loadBookWords(book.stickerIds)
                // The words' chunks (the quiz asks nothing else): their explanations written now where missing.
                dex.fillBookWords(book.stickerIds)
            }
        }
        .fullScreenCover(isPresented: $quizOpen) {
            if let book { CourseWordQuizView(place: place, book: book) }
        }
        .fullScreenCover(item: $session) { s in
            switch s.mode {
            case .previewFast: PreviewFastView(title: s.title, words: s.words)
            case .previewDeep: PreviewDeepView(title: s.title, words: s.words, start: StudyProgress.firstUndone(s.words))
            case .reviewFast:
                ReviewFastView(model: StudyReviewModel(
                    title: s.title, books: s.books, store: books, dex: dex, minutes: profile.dailyMinutes,
                    dailyLimit: profile.effectiveReviewLimit, fast: true))
            case .reviewDeep:
                ReviewDeepView(model: StudyReviewModel(
                    title: s.title, books: s.books, store: books, dex: dex, minutes: profile.dailyMinutes,
                    dailyLimit: profile.effectiveReviewLimit, fast: false))
            }
        }
    }

    private var making: some View {
        VStack(spacing: 12) {
            ProgressView()
            Text(L("この課の単語を単語帳に入れています…"))
                .scaledFont(size: 15, weight: .semibold)
                .foregroundStyle(Theme.muted)
        }
        .frame(maxWidth: .infinity, minHeight: 160)
        .background(RoundedRectangle(cornerRadius: 22, style: .continuous).fill(Theme.card))
        .waitBeam(true, cornerRadius: 22)
    }

    private var quizCard: some View {
        let best = store.progress.bestScore(.words, at: place)
        let passed = store.progress.hasPassed(.words, at: place)
        return Button {
            SoundService.shared.pon(open: true)
            Haptics.selection()
            quizOpen = true
        } label: {
            HStack(spacing: 14) {
                Image(systemName: passed ? "checkmark.seal.fill" : "checklist")
                    .font(.system(size: 22, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 48, height: 48)
                    .background(Circle().fill(.white.opacity(0.18)))
                VStack(alignment: .leading, spacing: 3) {
                    Text(L("小テスト"))
                        .scaledFont(size: 19, weight: .heavy)
                        .foregroundStyle(.white)
                    Text(best.map { L("最高 \($0)% · 80%で合格") } ?? L("10問 · 80%で合格"))
                        .scaledFont(size: 13, weight: .semibold)
                        .foregroundStyle(.white.opacity(0.85))
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right")
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(.white.opacity(0.85))
            }
            .padding(16)
            .background(RoundedRectangle(cornerRadius: 24, style: .continuous).fill(Theme.brandGradient))
            .shadow(color: Theme.primary.opacity(0.22), radius: 12, y: 5)
        }
        .buttonStyle(PressableStyle(scale: 0.98))
        .accessibilityIdentifier("course.words.quiz")
    }

    private func modes(_ book: Book) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach([(L("予習"), [StudyMode.previewFast, .previewDeep]), (L("復習"), [StudyMode.reviewFast, .reviewDeep])], id: \.0) { label, list in
                Text(label)
                    .scaledFont(size: 12, weight: .bold)
                    .foregroundStyle(Theme.muted)
                HStack(spacing: 10) {
                    ForEach(list, id: \.self) { m in modeButton(m, book: book) }
                }
            }
        }
        .padding(16)
        .background(RoundedRectangle(cornerRadius: 24, style: .continuous).fill(Theme.card))
        .shadow(color: .black.opacity(0.05), radius: 10, y: 3)
    }

    private func modeButton(_ mode: StudyMode, book: Book) -> some View {
        Button {
            Task { await open(mode, book: book) }
        } label: {
            HStack(spacing: 10) {
                ZStack {
                    if opening == mode {
                        ProgressView().controlSize(.small)
                    } else {
                        Image(systemName: mode.icon)
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(Theme.primaryInk)
                    }
                }
                .frame(width: 34, height: 34)
                .background(Circle().fill(Theme.inset))
                VStack(alignment: .leading, spacing: 2) {
                    Text(mode.name)
                        .scaledFont(size: 15, weight: .bold)
                        .foregroundStyle(Theme.foreground)
                    Text(mode.line)
                        .scaledFont(size: 11.5, weight: .medium)
                        .foregroundStyle(Theme.muted)
                        .lineLimit(2)
                        .minimumScaleFactor(0.85)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }
            .padding(10)
            .frame(maxWidth: .infinity, minHeight: 64, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Theme.surface2))
            .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
        .buttonStyle(.plain)
        .disabled(opening != nil)
    }

    private func open(_ mode: StudyMode, book: Book) async {
        SoundService.shared.pon(open: true)
        Haptics.selection()
        opening = mode
        defer { opening = nil }
        await dex.loadBookWords(book.stickerIds)
        let words = StudyWord.words([book], dex: dex)
        guard !words.isEmpty else { return }
        await WordPictures.shared.load(words.map(\.headword))
        session = StudySession(mode: mode, title: book.title, words: words, books: [book])
    }

    /// The lesson's words in the textbook's order, each list under its heading (生詞一, 生詞二).
    private func wordList(_ book: Book) -> some View {
        let entries = book.ordered
        return VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(entries.enumerated()), id: \.element.stickerId) { i, e in
                let part = BookOrder.split(e.section).part
                if i == 0 || BookOrder.split(entries[i - 1].section).part != part, let part {
                    Text(verbatim: part)
                        .scaledFont(size: 13, weight: .bold)
                        .foregroundStyle(Theme.muted)
                        .padding(.horizontal, 16)
                        .padding(.top, i == 0 ? 14 : 18)
                        .padding(.bottom, 4)
                        .taiwanGlyphs()
                } else if i > 0 {
                    Divider().overlay(Theme.border).padding(.leading, 52)
                }
                wordRow(e)
            }
        }
        .padding(.bottom, 6)
        .background(RoundedRectangle(cornerRadius: 24, style: .continuous).fill(Theme.card))
        .shadow(color: .black.opacity(0.05), radius: 10, y: 3)
    }

    private func wordRow(_ e: Book.Entry) -> some View {
        let w = dex.current(e.stickerId)?.word
        return HStack(spacing: 12) {
            Text(verbatim: e.number.map { String(format: "%02d", $0) } ?? "")
                .scaledFont(size: 12, weight: .bold)
                .monospacedDigit()
                .foregroundStyle(Theme.muted)
                .frame(width: 24, alignment: .trailing)
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: w?.headword ?? "")
                    .scaledFont(size: 22, weight: .bold)
                    .foregroundStyle(Theme.foreground)
                    .taiwanGlyphs()
                Text(verbatim: w?.pinyin ?? "")
                    .scaledFont(size: 13)
                    .foregroundStyle(Theme.muted)
            }
            Spacer(minLength: 8)
            Text(ReaderLanguage.gloss(ReaderLanguage.shown(w?.meaningJa)))
                .scaledFont(size: 14)
                .foregroundStyle(Theme.foreground)
                .multilineTextAlignment(.trailing)
                .lineLimit(2)
            Button {
                if let h = w?.headword { SoundService.shared.speak(h) }
            } label: {
                Image(systemName: "speaker.wave.2.fill")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(Theme.primaryInk)
                    .frame(width: 36, height: 36)
                    .background(Circle().fill(Theme.inset))
            }
            .buttonStyle(.plain)
            .accessibilityLabel(L("発音を聞く"))
        }
        .padding(.horizontal, 16)
        .frame(minHeight: 60)
    }
}

// MARK: - 文法

/// The lesson's grammar points: each written from the words learned so far (`makeGrammarPoint`) and opened as the
/// app's grammar page, which ends in its pattern drill.
struct CourseGrammarStepView: View {
    let place: CoursePlace
    @State private var store = CourseStore.shared
    @State private var openPoint: GrammarPoint?
    @State private var writing: Set<String> = []
    @State private var failed: Set<String> = []
    @State private var quizOpen = false

    private var lesson: CourseLesson? { store.lesson(place) }
    /// The pages written so far (the quiz is made from them).
    private var written: [GrammarPoint] { (lesson?.grammar ?? []).compactMap(\.point) }

    var body: some View {
        ZStack {
            AppBackground()
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Text(CourseStep.grammar.title)
                        .scaledFont(size: 28, weight: .heavy)
                        .foregroundStyle(Theme.foreground)
                    Text(L("例文とドリルは、ここまでに習った言葉だけで書いています。"))
                        .scaledFont(size: 14)
                        .foregroundStyle(Theme.muted)
                        .fixedSize(horizontal: false, vertical: true)
                    ForEach(lesson?.grammar ?? []) { item in row(item) }
                    if !written.isEmpty && writing.isEmpty {
                        quizCard.padding(.top, 6)
                    }
                }
                .frame(maxWidth: 640)
                .padding(.horizontal, 16)
                .padding(.bottom, 40)
                .frame(maxWidth: .infinity)
            }
        }
        .navigationBarTitleDisplayMode(.inline)
        .fullScreenCover(item: $openPoint) { GrammarPageView(point: $0) }
        .fullScreenCover(isPresented: $quizOpen) { CourseGrammarQuizView(place: place, points: written) }
        .task { await writeWaiting() }
    }

    private var quizCard: some View {
        let best = store.progress.bestScore(.grammar, at: place)
        let passed = store.progress.hasPassed(.grammar, at: place)
        return Button {
            SoundService.shared.pon(open: true)
            Haptics.selection()
            quizOpen = true
        } label: {
            HStack(spacing: 14) {
                Image(systemName: passed ? "checkmark.seal.fill" : "checklist")
                    .font(.system(size: 22, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 48, height: 48)
                    .background(Circle().fill(.white.opacity(0.18)))
                VStack(alignment: .leading, spacing: 3) {
                    Text(L("小テスト"))
                        .scaledFont(size: 19, weight: .heavy)
                        .foregroundStyle(.white)
                    Text(best.map { L("最高 \($0)% · 80%で合格") } ?? L("10問 · 80%で合格"))
                        .scaledFont(size: 13, weight: .semibold)
                        .foregroundStyle(.white.opacity(0.85))
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right")
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(.white.opacity(0.85))
            }
            .padding(16)
            .background(RoundedRectangle(cornerRadius: 24, style: .continuous).fill(Theme.brandGradient))
            .shadow(color: Theme.primary.opacity(0.22), radius: 12, y: 5)
        }
        .buttonStyle(PressableStyle(scale: 0.98))
        .accessibilityIdentifier("course.grammar.quiz")
    }

    /// The lesson's pages not written yet, one after another from the top (each can take up to about a minute; one
    /// at a time keeps the order of the lesson and the cost in view). A page that could not be written waits for
    /// 「もう一度」.
    private func writeWaiting() async {
        for item in lesson?.grammar ?? [] where item.point == nil && !failed.contains(item.id) {
            if Task.isCancelled { return }
            guard store.lesson(place)?.grammar.first(where: { $0.id == item.id })?.point == nil else { continue }
            await write(item)
        }
    }

    @ViewBuilder private func row(_ item: CourseItem) -> some View {
        if let point = item.point {
            Button {
                SoundService.shared.pon(open: true)
                Haptics.selection()
                openPoint = point
            } label: {
                HStack(alignment: .center, spacing: 12) {
                    VStack(alignment: .leading, spacing: 10) {
                        FormulaBlocks(parts: point.formula, size: 17, centered: false)
                        Text(point.gist.replacingOccurrences(of: "**", with: ""))  // lang-ok: written in the owner's language
                            .scaledFont(size: 14.5)
                            .foregroundStyle(Theme.muted)
                            .lineLimit(2)
                            .multilineTextAlignment(.leading)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(Theme.muted.opacity(0.7))
                }
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 22, style: .continuous).fill(Theme.card))
                .shadow(color: .black.opacity(0.05), radius: 10, y: 3)
                .contentShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("course.grammar.\(item.key)")
        } else {
            VStack(alignment: .leading, spacing: 10) {
                Text(verbatim: item.source?.pattern ?? item.key)
                    .scaledFont(size: 18, weight: .bold)
                    .foregroundStyle(Theme.foreground)
                    .taiwanGlyphs()
                if let about = item.source?.about, !about.isEmpty {
                    Text(about)  // lang-ok: written in the owner's language when the page was read
                        .scaledFont(size: 14)
                        .foregroundStyle(Theme.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if writing.contains(item.id) {
                    HStack(spacing: 8) {
                        ProgressView()
                        Text(L("習った言葉だけで解説を書いています…"))
                            .scaledFont(size: 13, weight: .semibold)
                            .foregroundStyle(Theme.muted)
                    }
                } else if failed.contains(item.id) {
                    Text(L("まだ作れませんでした。少し時間をおいて、もう一度お試しください。"))
                        .scaledFont(size: 13)
                        .foregroundStyle(Theme.destructive)
                        .fixedSize(horizontal: false, vertical: true)
                    Button {
                        Task { await write(item) }
                    } label: {
                        Label(L("もう一度"), systemImage: "arrow.clockwise")
                            .scaledFont(size: 15, weight: .semibold)
                            .foregroundStyle(.white)
                            .padding(.horizontal, 18)
                            .frame(minHeight: 44)
                            .background(Theme.primary, in: Capsule())
                    }
                    .buttonStyle(PressableStyle(scale: 0.97))
                } else {
                    Text(L("順番に作ります…"))
                        .scaledFont(size: 13, weight: .semibold)
                        .foregroundStyle(Theme.muted)
                }
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 22, style: .continuous).fill(Theme.card))
            .waitBeam(writing.contains(item.id), cornerRadius: 22)
            .accessibilityIdentifier("course.grammar.\(item.key)")
        }
    }

    /// The server writes the point from the learner's words so far (`makeGrammarPoint`) and keeps it in the row.
    private func write(_ item: CourseItem) async {
        guard let pattern = item.source?.pattern else { return }
        writing.insert(item.id)
        failed.remove(item.id)
        defer { writing.remove(item.id) }
        struct Reply: Decodable { let ok: Bool? }
        var data: [String: Any] = ["level": item.level, "part": item.part, "lesson": item.lesson, "pattern": pattern,
                                   "position": item.position, "key": item.key]
        if let about = item.source?.about { data["about"] = about }
        let reply = try? await NativeAPI.call("makeGrammarPoint", data, as: Reply.self, timeout: 90)
        if reply?.ok == true {
            await store.load(force: true)
        } else {
            failed.insert(item.id)
        }
    }
}
