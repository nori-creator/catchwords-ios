import SwiftUI

/// 学習 (developer only while it is built): the wordbooks first — each with its four modes, 予習 ファスト・じっくり and 復習
/// ファスト・じっくり (owner 2026-12-06: 「まず単語帳の予習、復習機能を仕上げたい。その後文法などの学習モードに取り掛かる」) —
/// then the grammar points by TOCFL level (the 設計図's road, Level 1 → 6). A grammar row opens the point's lesson
/// (`GrammarPageView`), which ends in its pattern drill.
///
/// It is the developer's 学習 tab (owner 2026-12-07: タブの「復習」を「学習」に), its 学習｜図鑑｜単語帳 switch at the top
/// right going to the reviews as they were.
struct StudyHomeView: View {
    @Environment(AppRouter.self) private var router
    @Environment(BookStore.self) private var books
    @Environment(DexStore.self) private var dex
    @Environment(ProfileStore.self) private var profile
    @State private var points: [GrammarPoint] = []
    @State private var openPoint: GrammarPoint?
    @State private var session: StudySession?
    @State private var opening: String?
    /// The wordbook whose four modes are open in the list (nil: the first one). One at a time, so ten books stay a short
    /// list instead of forty big buttons.
    @State private var shownBook: String?
    /// 発音's practice opened from 学習 (it was under 設定 › 開発者, owner 2026-12-10).
    @State private var pron: StudyPronScreen?
    /// A part to open the page at ("books", "grammar", "pron"): CI's pictures of the page below its top.
    var startAt: String? = nil

    private var levels: [Int] { Array(Set(points.map(\.level))).sorted() }

    var body: some View {
        ZStack {
            // The same ground as the reviews it switches with.
            AppBackground()
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 22) {
                        header
                        // つづきから and コース (the textbook, the owner's own rows; nothing shows without them).
                        CourseSection()
                        bookSection
                            .id("books")
                        pronunciationSection
                            .id("pron")
                        // The grammar pages written before the course (its lessons hold their own): last, so 文法 is
                        // not two places at the top.
                        if !points.isEmpty {
                            Text(L("ほかの文法"))
                                .scaledFont(size: 22, weight: .heavy)
                                .foregroundStyle(Theme.foreground)
                                .padding(.top, 8)
                                .id("grammar")
                        }
                        ForEach(levels, id: \.self) { level in
                            VStack(alignment: .leading, spacing: 10) {
                                Text(verbatim: "TOCFL \(level)")
                                    .scaledFont(size: 13, weight: .bold)
                                    .foregroundStyle(Theme.muted)
                                    .padding(.leading, 4)
                                VStack(spacing: 10) {
                                    ForEach(points.filter { $0.level == level }, id: \.id) { point in
                                        row(point)
                                    }
                                }
                            }
                        }
                    }
                    .frame(maxWidth: 640)
                    .padding(.horizontal, 16)
                    .padding(.bottom, router.barRoom(120, rail: 32))
                    .frame(maxWidth: .infinity)
                }
                .task {
                    guard let startAt else { return }
                    try? await Task.sleep(for: .milliseconds(400))
                    proxy.scrollTo(startAt, anchor: .top)
                }
            }
        }
        .onAppear { points = GrammarBook.points(lang: L10n.lang) }
        .task { await books.load() }
        .fullScreenCover(item: $openPoint) { GrammarPageView(point: $0) }
        .sheet(item: $pron) { $0.view }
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

    private var header: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 4) {
                // The title and the switch at the top right, as on the reviews' own pages (26 heavy).
                HStack(alignment: .center, spacing: 10) {
                    Text(L("学習"))
                        .scaledFont(size: 26, weight: .heavy)
                        .foregroundStyle(Theme.foreground)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                    Spacer(minLength: 8)
                    DexBookSwitch(books: router.reviewBooks, tab: .review)
                }
            }
        }
        .padding(.top, 8)
    }

    private func row(_ point: GrammarPoint) -> some View {
        Button {
            SoundService.shared.pon(open: true)
            Haptics.selection()
            openPoint = point
        } label: {
            HStack(alignment: .center, spacing: 12) {
                VStack(alignment: .leading, spacing: 10) {
                    FormulaBlocks(parts: point.formula, size: 17, centered: false)
                    markedText(point.gist, size: 14.5, weight: .regular, color: Theme.muted)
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
        .accessibilityLabel(point.pattern)
    }
}

// MARK: - The wordbooks

/// What a study screen opens with: the mode and the words, read before it opens.
struct StudySession: Identifiable {
    let id = UUID()
    let mode: StudyMode
    let title: String
    let words: [StudyWord]
    /// The books the words are from (the review reads their review state itself).
    let books: [Book]
}

enum StudyMode: CaseIterable {
    case previewFast, previewDeep, reviewFast, reviewDeep

    var name: String {
        switch self {
        case .previewFast, .reviewFast: L("ファスト")
        case .previewDeep, .reviewDeep: L("じっくり")
        }
    }

    var icon: String {
        switch self {
        case .previewFast, .reviewFast: "bolt.fill"
        case .previewDeep: "text.book.closed.fill"
        case .reviewDeep: "mic.fill"
        }
    }

    /// One line under the name: what the mode does.
    var line: String {
        switch self {
        case .previewFast: L("絵と字で意味を想像する")
        case .previewDeep: L("型をまねて、言ってみる")
        case .reviewFast: L("チャンクをすばやく選ぶ")
        case .reviewDeep: L("声に出して使う")
        }
    }
}

extension StudyHomeView {
    @ViewBuilder var bookSection: some View {
        Text(L("単語帳"))
            .scaledFont(size: 22, weight: .heavy)
            .foregroundStyle(Theme.foreground)
        // The wordbooks' doors, gathered here from the camera, the 図鑑 and the review (owner 2026-12-10).
        HStack(spacing: 10) {
            door(L("本棚"), icon: "books.vertical.fill", id: "study.shelf") { go(.shelf) }
            door(L("文字で撮る"), icon: "text.viewfinder", id: "study.scan") {
                SoundService.shared.pon(open: true)
                Haptics.selection()
                router.scanPagesFromStudy()
            }
            door(L("単語帳の復習"), icon: "rectangle.stack.fill", id: "study.bookReview") { go(.bookReview) }
        }
        if !books.hasLoaded {
            ProgressView().frame(maxWidth: .infinity, minHeight: 120)
        } else if books.shelfBooks.isEmpty {
            Text(StudyFeature.enabled && !books.books.isEmpty
                 ? L("教科書の単語帳はコースにあります。ほかに文字で撮った単語帳が、ここに並びます。")
                 : L("文字で撮った単語帳が、ここに並びます。"))
                .scaledFont(size: 15)
                .foregroundStyle(Theme.muted)
                .frame(maxWidth: .infinity, minHeight: 80)
        } else {
            VStack(spacing: 0) {
                ForEach(Array(books.shelfBooks.enumerated()), id: \.element.id) { i, book in
                    if i > 0 { Divider().overlay(Theme.border).padding(.leading, 66) }
                    bookRow(book)
                    if isShown(book) {
                        bookModes(book)
                            .padding(.horizontal, 14)
                            .padding(.bottom, 16)
                            .transition(.opacity.combined(with: .move(edge: .top)))
                    }
                }
            }
            .background(RoundedRectangle(cornerRadius: 24, style: .continuous).fill(Theme.card))
            .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
            .shadow(color: .black.opacity(0.05), radius: 10, y: 3)
        }
    }

    private func isShown(_ book: Book) -> Bool { (shownBook ?? books.shelfBooks.first?.id) == book.id }

    /// One of the wordbooks' doors: the icon in its round well over its name, on a white card.
    private func door(_ title: String, icon: String, id: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 8) {
                Image(systemName: icon)
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(Theme.primaryInk)
                    .frame(width: 40, height: 40)
                    .background(Circle().fill(Theme.inset))
                Text(title)
                    .scaledFont(size: 13.5, weight: .bold)
                    .foregroundStyle(Theme.foreground)
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
                    .minimumScaleFactor(0.8)
            }
            .padding(.vertical, 14)
            .padding(.horizontal, 6)
            .frame(maxWidth: .infinity, minHeight: 96)
            .background(RoundedRectangle(cornerRadius: 22, style: .continuous).fill(Theme.card))
            .shadow(color: .black.opacity(0.05), radius: 10, y: 3)
            .contentShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier(id)
    }

    private func go(_ room: StudyRoom) {
        SoundService.shared.pon(open: true)
        Haptics.selection()
        withAnimation(.easeInOut(duration: 0.25)) { router.studyRoom = room }
    }

    /// 発音: every pronunciation screen, in one card of rows — the daily practice, the checkup, tone listening, the catch
    /// by speaking and the lab (owner 2026-12-10: 「設定の開発者の発音の機能…学習モードで統合してほしい」).
    var pronunciationSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(L("発音"))
                .scaledFont(size: 22, weight: .heavy)
                .foregroundStyle(Theme.foreground)
                .padding(.top, 8)
            VStack(spacing: 0) {
                ForEach(Array(StudyPronScreen.allCases.enumerated()), id: \.element) { i, screen in
                    if i > 0 { Divider().overlay(Theme.border).padding(.leading, 62) }
                    pronRow(screen)
                }
            }
            .background(RoundedRectangle(cornerRadius: 22, style: .continuous).fill(Theme.card))
            .shadow(color: .black.opacity(0.05), radius: 10, y: 3)
        }
    }

    private func pronRow(_ screen: StudyPronScreen) -> some View {
        Button {
            SoundService.shared.pon(open: true)
            Haptics.selection()
            pron = screen
        } label: {
            HStack(spacing: 12) {
                Image(systemName: screen.icon)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Theme.primaryInk)
                    .frame(width: 34, height: 34)
                    .background(Circle().fill(Theme.inset))
                Text(screen.title)
                    .scaledFont(size: 16, weight: .semibold)
                    .foregroundStyle(Theme.foreground)
                Spacer(minLength: 0)
                Image(systemName: "chevron.right")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(Theme.muted.opacity(0.7))
            }
            .padding(.horizontal, 16)
            .frame(minHeight: 58)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("study.pron.\(screen.rawValue)")
    }

    /// A wordbook in the list: its cover, title and words; tapping opens its four modes under it.
    private func bookRow(_ book: Book) -> some View {
        let shown = isShown(book)
        return Button {
            guard !shown else { return }
            Haptics.selection()
            withAnimation(.snappy(duration: 0.3)) { shownBook = book.id }
        } label: {
            HStack(spacing: 14) {
                BookCoverView(book: book, width: 36, showsDue: false)
                VStack(alignment: .leading, spacing: 2) {
                    Text(book.title)  // lang-ok: the learner's own title for the book
                        .scaledFont(size: 16.5, weight: .bold)
                        .foregroundStyle(Theme.foreground)
                        .lineLimit(1)
                    Text(L("\(book.entries.count)語"))
                        .scaledFont(size: 13, weight: .semibold)
                        .foregroundStyle(Theme.muted)
                }
                Spacer(minLength: 8)
                Image(systemName: "chevron.down")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(Theme.muted.opacity(0.7))
                    .rotationEffect(.degrees(shown ? 0 : -90))
            }
            .padding(.horizontal, 16)
            .frame(minHeight: 66)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(shown ? .isSelected : [])
        .accessibilityIdentifier("study.book.\(book.id)")
    }

    /// The open wordbook's modes: 予習 and 復習, each a group of two rows (ファスト, じっくり) with what the mode does.
    private func bookModes(_ book: Book) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            modeGroup(L("予習"), [.previewFast, .previewDeep], book: book)
            modeGroup(L("復習"), [.reviewFast, .reviewDeep], book: book)
        }
    }

    private func modeGroup(_ label: String, _ modes: [StudyMode], book: Book) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(label)
                .scaledFont(size: 13, weight: .bold)
                .foregroundStyle(Theme.muted)
                .padding(.leading, 4)
            VStack(spacing: 0) {
                ForEach(Array(modes.enumerated()), id: \.element) { i, m in
                    if i > 0 { Divider().overlay(Theme.border).padding(.leading, 56) }
                    modeButton(m, book: book)
                }
            }
            .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(Theme.surface2))
        }
    }

    private func modeButton(_ mode: StudyMode, book: Book) -> some View {
        let key = book.id + "-" + mode.name + mode.icon
        return Button {
            Task { await open(mode, book: book, key: key) }
        } label: {
            HStack(spacing: 12) {
                ZStack {
                    if opening == key {
                        ProgressView().controlSize(.small)
                    } else {
                        Image(systemName: mode.icon)
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(Theme.primaryInk)
                    }
                }
                .frame(width: 32, height: 32)
                .background(Circle().fill(Theme.inset))
                VStack(alignment: .leading, spacing: 1) {
                    Text(mode.name)
                        .scaledFont(size: 15.5, weight: .bold)
                        .foregroundStyle(Theme.foreground)
                    Text(mode.line)
                        .scaledFont(size: 13)
                        .foregroundStyle(Theme.muted)
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(Theme.muted.opacity(0.7))
            }
            .padding(.horizontal, 12)
            .frame(minHeight: 58)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(opening != nil)
        .accessibilityIdentifier("study.\(mode)")
    }

    private func open(_ mode: StudyMode, book: Book, key: String) async {
        SoundService.shared.pon(open: true)
        Haptics.selection()
        opening = key
        defer { opening = nil }
        await dex.loadBookWords(book.stickerIds)
        let words = StudyWord.words([book], dex: dex)
        guard !words.isEmpty else { return }
        await WordPictures.shared.load(words.map(\.headword))
        session = StudySession(mode: mode, title: book.title, words: words, books: [book])
    }
}

/// 学習 › 発音's screens (each a sheet with its own navigation and 閉じる). 発音でキャッチ and the lab (natives' recordings and
/// the accuracy tables) were under 設定 › 開発者 until 2026-12-10.
enum StudyPronScreen: String, CaseIterable, Identifiable {
    case daily, checkup, listening, pronCatch, lab
    var id: String { rawValue }

    var title: String {
        switch self {
        case .daily: L("毎日の発音練習")
        case .checkup: L("発音の健康診断")
        case .listening: L("聞き分け")
        case .pronCatch: L("発音でキャッチ（試作）")
        case .lab: L("発音ラボ")
        }
    }

    var icon: String {
        switch self {
        case .daily: "calendar.badge.clock"
        case .checkup: "stethoscope"
        case .listening: "ear"
        case .pronCatch: "mic.circle"
        case .lab: "waveform"
        }
    }

    @ViewBuilder var view: some View {
        switch self {
        case .daily: DailyPracticeView()
        case .checkup: CheckupView()
        case .listening: ListeningDrillView()
        case .pronCatch: PronunciationCatchView()
        case .lab: PronunciationLabView()
        }
    }
}
