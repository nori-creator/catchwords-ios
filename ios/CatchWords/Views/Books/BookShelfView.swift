import SwiftUI

/// The 図鑑 and 復習 tabs' top switch: 図鑑｜単語帳 (owner 2026-11-28: 図鑑と単語帳は分ける, the switch at the top of the
/// tab; the review too: 復習も「図鑑｜単語帳」).
struct DexBookSwitch: View {
    enum Tab { case dex, review }
    let books: Bool
    var tab: Tab = .dex
    /// On the shelf's dark woods the glass is dark.
    var dark = false
    @Environment(AppRouter.self) private var router
    @Environment(\.colorScheme) private var scheme

    /// The developer's 学習 tab: 学習 first, then the 図鑑's review (owner 2026-12-07). The wordbooks — their shelf and
    /// their review — live inside 学習 (owner 2026-12-10: 「図鑑モードに単語帳のセクション…MTC のものはすべて、学習モードの
    /// ところに固めてほしい」), so the developer's 図鑑 tab has no switch and the 学習 tab's is 学習｜図鑑.
    private var hasStudy: Bool { tab == .review && StudyFeature.enabled }
    private var studyOn: Bool { hasStudy && router.reviewStudy }

    var body: some View {
        if tab == .dex && StudyFeature.enabled {
            EmptyView()
        } else {
            HStack(spacing: 0) {
                if hasStudy {
                    segment(L("学習"), on: studyOn, id: "review.switch.study") { showStudy() }
                }
                segment(L("図鑑"), on: !books && !studyOn, id: tab == .dex ? "dex.switch.dex" : "review.switch.dex") { show(false) }
                if !hasStudy {
                    segment(L("単語帳"), on: books && !studyOn, id: tab == .dex ? "dex.switch.books" : "review.switch.books") { show(true) }
                }
            }
            .padding(3)
            .glassCard(20)
            // The app's own scheme unless on the shelf's dark woods (forcing light left a white pill with white text in
            // dark mode).
            .environment(\.colorScheme, dark ? .dark : scheme)
        }
    }

    private func segment(_ title: String, on: Bool, id: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .scaledFont(size: 15, weight: .semibold)
                .lineLimit(1)
                .foregroundStyle(textColor(on))
                .padding(.horizontal, 14)
                .frame(minHeight: 34)
                .background {
                    if on {
                        Capsule().fill(dark ? Color.white.opacity(0.2) : Self.pill)
                            .shadow(color: .black.opacity(dark ? 0 : 0.12), radius: 2, y: 1)
                    }
                }
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
        .accessibilityIdentifier(id)
    }

    /// The chosen side: white on light glass, a lifted grey on dark glass (as the system's segmented control).
    private static let pill = Color(light: 0xFFFFFF, dark: 0x4C525C)

    private func textColor(_ on: Bool) -> Color {
        if dark { return on ? Color.white : Color.white.opacity(0.7) }
        return on ? Theme.foreground : Theme.muted
    }

    private func show(_ books: Bool) {
        let now = tab == .dex ? router.dexBooks : router.reviewBooks
        guard now != books || studyOn else { return }
        SoundService.shared.pon(open: true)
        Haptics.selection()
        withAnimation(.easeInOut(duration: 0.25)) {
            if tab == .dex {
                router.dexBooks = books
            } else {
                router.reviewBooks = books
                router.reviewStudy = false
            }
        }
    }

    private func showStudy() {
        guard !studyOn else { return }
        SoundService.shared.pon(open: true)
        Haptics.selection()
        withAnimation(.easeInOut(duration: 0.25)) {
            router.reviewStudy = true
            router.studyRoom = .home
        }
    }
}

/// 単語帳 (the 図鑑 tab's other side): the learner's wordbooks standing on a shelf (owner 2026-11-29: oak, covers in
/// three columns; the layout, the shelf and what each book shows change from the Liquid Glass panel).
struct BookShelfView: View {
    @Environment(BookStore.self) private var store
    @Environment(DexStore.self) private var dex
    @Environment(AppRouter.self) private var router
    @AppStorage("shelf.layout") private var layoutRaw = ShelfLayout.three.rawValue
    @AppStorage("shelf.material") private var materialRaw = ShelfMaterial.oak.rawValue
    @AppStorage("shelf.details") private var detailsRaw = ShelfDetails().raw
    @State private var panelOpen: Bool
    @State private var path: [String] = []
    @State private var renaming: Book?
    @State private var newTitle = ""
    @State private var deleting: Book?
    /// 「ほかの単語帳にまとめる」 from a book's menu on the shelf (owner 2026-12-05).
    @State private var merging: Book?
    /// 背表紙を変える from a book's long press (owner 2026-12-06, `SpinePhotoFlow`).
    @State private var spineRequest: SpinePhotoFlow.Request?

    /// Opened from 学習 (the developer's tab): 「‹ 学習」 in place of the 図鑑｜単語帳 switch.
    private let onBack: (() -> Void)?

    init(startsWithPanel: Bool = false, onBack: (() -> Void)? = nil) {
        _panelOpen = State(initialValue: startsWithPanel)
        self.onBack = onBack
    }

    private var layout: ShelfLayout { ShelfLayout(rawValue: layoutRaw) ?? .three }

    /// The clock's colour over the wall: white on the dark woods, dark on oak and concrete, the app's own otherwise.
    private var statusTone: StatusBarTone {
        if material.isDark { return .light }
        if material == .none || material == .glass { return .automatic }
        return .dark
    }
    private var material: ShelfMaterial { ShelfMaterial(rawValue: materialRaw) ?? .oak }
    private var details: ShelfDetails { ShelfDetails(raw: detailsRaw) }

    var body: some View {
        NavigationStack(path: $path) {
            ZStack(alignment: .top) {
                ShelfWall(material: material)
                content
                header
            }
            .overlay(alignment: .bottom) {
                if panelOpen {
                    ShelfPanel(layout: $layoutRaw, material: $materialRaw, details: $detailsRaw)
                        .padding(.horizontal, 10)
                        .padding(.bottom, router.barRoom(92, rail: 16))
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
            .navigationTitle(L("単語帳"))
            .toolbar(.hidden, for: .navigationBar)
            .navigationDestination(for: String.self) { id in
                BookPageView(bookId: id) { path.removeAll() }
            }
        }
        .statusBarTone(statusTone)
        .task { await store.load() }
        .onAppear { openRequested() }
        .onChange(of: router.openBookId) { _, _ in openRequested() }
        .alert(L("名前を変える"), isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
            TextField(L("単語帳の名前"), text: $newTitle)
            Button(L("キャンセル"), role: .cancel) { renaming = nil }
            Button(L("保存")) { rename() }
        }
        .sheet(item: $merging) { b in
            BookMoveSheet(sourceId: b.id, stickerIds: nil) { target in
                merging = nil
                if let target { path = [target] }
            }
        }
        .spinePhotoFlow($spineRequest)
        .confirmationDialog(L("この単語帳を削除しますか？"),
                            isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
                            titleVisibility: .visible, presenting: deleting) { book in
            Button(L("削除"), role: .destructive) { delete(book) }
            Button(L("キャンセル"), role: .cancel) {}
        } message: { _ in
            Text(L("図鑑にある言葉は図鑑に残ります。この単語帳だけの言葉は消えます。"))
        }
    }

    /// A book asked to open (a page just read into it): pushed once the shelf has its books.
    private func openRequested() {
        guard let id = router.openBookId else { return }
        router.openBookId = nil
        panelOpen = false
        path = [id]
    }

    // MARK: Header

    private var header: some View {
        HStack(spacing: 10) {
            if let onBack {
                StudyBackPill(dark: material.isDark, action: onBack)
            } else {
                DexBookSwitch(books: true, dark: material.isDark)
            }
            Spacer(minLength: 0)
            Button {
                Haptics.selection()
                withAnimation(.spring(response: 0.42, dampingFraction: 0.86)) { panelOpen.toggle() }
            } label: {
                Image(systemName: panelOpen ? "checkmark" : "slider.horizontal.3")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(material.isDark ? .white : Theme.foreground)
                    .frame(width: 40, height: 40)
                    .contentTransition(.symbolEffect(.replace))
                    .glassCard(20)
                    .environment(\.colorScheme, material.isDark ? .dark : .light)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(panelOpen ? L("完了") : L("表示を変える"))
            .accessibilityIdentifier("shelf.panel")
        }
        .padding(.horizontal, 16)
        .padding(.top, 4)
    }

    // MARK: Shelves

    @ViewBuilder private var content: some View {
        if !store.hasLoaded {
            ProgressView().tint(material.ink).frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if store.shelfBooks.isEmpty {
            empty
        } else {
            GeometryReader { g in
                ScrollView {
                    shelves(width: g.size.width)
                        .padding(.top, 64)
                        .padding(.bottom, router.barRoom(130, rail: 40) + (panelOpen ? 220 : 0))
                }
                .scrollIndicators(.hidden)
                .refreshable { await store.load(force: true) }
            }
        }
    }

    @ViewBuilder private func shelves(width: CGFloat) -> some View {
        switch layout {
        case .list: listRows
        case .spines: spineRows(width: width)
        default:
            if material == .none { plainGrid(width: width) } else { boardRows(width: width) }
        }
    }

    private func bookWidth(_ width: CGFloat) -> CGFloat {
        let c = CGFloat(layout.columns)
        return max(40, (width - 36 - 16 * (c - 1)) / c)
    }

    /// Rows of books standing on boards, their labels under the board.
    private func boardRows(width: CGFloat) -> some View {
        let c = layout.columns
        let w = bookWidth(width)
        let rows = stride(from: 0, to: store.shelfBooks.count, by: c).map { Array(store.shelfBooks[$0..<min($0 + c, store.shelfBooks.count)]) }
        return VStack(spacing: 26) {
            ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                VStack(spacing: 0) {
                    HStack(alignment: .bottom, spacing: 16) {
                        ForEach(row) { b in bookButton(b, width: w) }
                        ForEach(0..<(c - row.count), id: \.self) { _ in Color.clear.frame(width: w, height: 1) }
                    }
                    .padding(.horizontal, 18)
                    .padding(.bottom, -4)
                    .zIndex(1)
                    ShelfBoard(material: material)
                    HStack(alignment: .top, spacing: 16) {
                        ForEach(row) { b in
                            BookLabel(book: b, progress: store.progress(b, dex: dex), details: details, material: material,
                                      compact: layout == .four)
                                .frame(width: w, alignment: .leading)
                        }
                        ForEach(0..<(c - row.count), id: \.self) { _ in Color.clear.frame(width: w, height: 1) }
                    }
                    .padding(.horizontal, 18)
                    .padding(.top, 10)
                }
            }
        }
    }

    /// No shelf: the books in a grid, each label under its book.
    private func plainGrid(width: CGFloat) -> some View {
        let w = bookWidth(width)
        return LazyVGrid(columns: Array(repeating: GridItem(.fixed(w), spacing: 16, alignment: .top), count: layout.columns),
                         alignment: .center, spacing: 26) {
            ForEach(store.shelfBooks) { b in
                VStack(alignment: .leading, spacing: 10) {
                    bookButton(b, width: w)
                    BookLabel(book: b, progress: store.progress(b, dex: dex), details: details, material: material,
                              compact: layout == .four)
                }
                .frame(width: w)
            }
        }
        .padding(.horizontal, 18)
        .padding(.top, 6)
    }

    private var listRows: some View {
        LazyVStack(spacing: 8) {
            ForEach(store.shelfBooks) { b in
                let p = store.progress(b, dex: dex)
                Button { open(b) } label: {
                    HStack(spacing: 12) {
                        BookCoverView(book: b, width: 46, due: p.due, showsDue: false)
                        BookLabel(book: b, progress: p, details: details, material: material, compact: false)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        if details.due && p.due > 0 {
                            Text(verbatim: "\(p.due)")
                                .font(.system(size: 12, weight: .bold).monospacedDigit())
                                .foregroundStyle(.white)
                                .padding(.horizontal, 6)
                                .frame(minWidth: 22, minHeight: 22)
                                .background(Color(hex: 0xFF3B30), in: Capsule())
                                .accessibilityLabel(L("今日の復習 \(p.due)語"))
                        }
                        Image(systemName: "chevron.right")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(material.ink.opacity(0.45))
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                    .glassCard(16)
                    .environment(\.colorScheme, material.isDark ? .dark : .light)
                    .contentShape(.rect(cornerRadius: 16))
                }
                .buttonStyle(.plain)
                .contextMenu { menu(b) }
                .accessibilityIdentifier("shelf.book")
            }
        }
        .padding(.horizontal, 14)
        .padding(.top, 6)
    }

    /// A spine's height on the board: cloth books differ a little (by their place in the row); a photographed spine is
    /// the real book's, all of a height (a textbook series stands even).
    static func spineHeight(_ b: Book, _ i: Int) -> CGFloat {
        b.spinePath != nil ? 200 : 168 + CGFloat((b.entries.count * 7 + i * 13) % 40)
    }

    /// Books seen from their spines, as many to a board as fit.
    private func spineRows(width: CGFloat) -> some View {
        let maxW = width - 36
        var rows: [[(Book, CGFloat)]] = [[]]
        var sum: CGFloat = 0
        for b in store.shelfBooks {
            let w = BookSpineView.width(for: b, height: Self.spineHeight(b, 0), cloth: max(28, min(46, 22 + CGFloat(b.entries.count) / 12)))
            if sum + w + 3 > maxW, !(rows.last?.isEmpty ?? true) {
                rows.append([])
                sum = 0
            }
            rows[rows.count - 1].append((b, w))
            sum += w + 3
        }
        return VStack(spacing: 26) {
            ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                VStack(spacing: 0) {
                    HStack(alignment: .bottom, spacing: 3) {
                        ForEach(Array(row.enumerated()), id: \.offset) { i, item in
                            let h = Self.spineHeight(item.0, i)
                            Button { open(item.0) } label: {
                                BookSpineView(book: item.0, width: item.1, height: h, showsCount: details.count)
                            }
                            .buttonStyle(LiftStyle(lift: 6))
                            .contextMenu { menu(item.0) }
                            .accessibilityIdentifier("shelf.book")
                        }
                        Spacer(minLength: 0)
                    }
                    .frame(height: 210, alignment: .bottom)
                    .padding(.horizontal, 18)
                    .padding(.bottom, -4)
                    .zIndex(1)
                    ShelfBoard(material: material)
                }
            }
        }
    }

    private func bookButton(_ b: Book, width: CGFloat) -> some View {
        Button { open(b) } label: {
            BookCoverView(book: b, width: width, due: store.progress(b, dex: dex).due, showsDue: details.due)
        }
        .buttonStyle(LiftStyle(lift: 3))
        .contextMenu { menu(b) }
        .accessibilityIdentifier("shelf.book")
    }

    @ViewBuilder private func menu(_ b: Book) -> some View {
        Button { open(b) } label: { Label(L("開く"), systemImage: "book") }
        Button {
            newTitle = b.title
            renaming = b
        } label: { Label(L("名前を変える"), systemImage: "pencil") }
        Button { merging = b } label: { Label(L("ほかの単語帳にまとめる"), systemImage: "arrow.triangle.merge") }
        Menu {
            if SystemCameraPicker.isAvailable {
                Button { spineRequest = .init(bookId: b.id, source: .camera) } label: { Label(L("写真を撮る"), systemImage: "camera") }
            }
            Button { spineRequest = .init(bookId: b.id, source: .library) } label: {
                Label(L("写真から選ぶ"), systemImage: "photo.on.rectangle")
            }
            if b.spinePath != nil {
                Button {
                    Task { if let m = await store.update(b.id, spinePath: .some(nil)) { router.showNotice(m) } }
                } label: { Label(L("元の背表紙に戻す"), systemImage: "arrow.uturn.backward") }
            }
        } label: { Label(L("背表紙を変える"), systemImage: "books.vertical") }
        Button(role: .destructive) { deleting = b } label: { Label(L("削除"), systemImage: "trash") }
    }

    private func open(_ b: Book) {
        guard !panelOpen else {
            withAnimation(.spring(response: 0.42, dampingFraction: 0.86)) { panelOpen = false }
            return
        }
        SoundService.shared.pon(open: true)
        path.append(b.id)
    }

    private func rename() {
        guard let b = renaming else { return }
        let t = newTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        renaming = nil
        guard !t.isEmpty, t != b.title else { return }
        Task { if let m = await store.update(b.id, title: String(t.prefix(80))) { router.showNotice(m) } }
    }

    private func delete(_ b: Book) {
        deleting = nil
        Task { if let m = await store.delete(b.id) { router.showNotice(m) } }
    }

    // MARK: Empty

    private var empty: some View {
        VStack(spacing: 0) {
            Spacer(minLength: 90)
            VStack(spacing: 10) {
                Text(L("まだ単語帳がありません"))
                    .scaledFont(size: 20, weight: .bold)
                    .foregroundStyle(material.ink)
                Text(onBack == nil ? L("カメラを「文字」にして教科書や本の頁を撮ると、読み取った言葉がここで単語帳になります。")
                     : L("「文字で撮る」で教科書や本の頁を撮ると、読み取った言葉がここで単語帳になります。"))
                    .scaledFont(size: 15)
                    .foregroundStyle(material.subInk)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                Button {
                    if onBack != nil {
                        router.scanPagesFromStudy()
                    } else {
                        router.cameraTextMode = true
                        router.tab = .camera
                    }
                } label: {
                    Label(L("文字で撮る"), systemImage: "text.viewfinder")
                        .scaledFont(size: 16, weight: .semibold)
                        .foregroundStyle(.white)
                        .padding(.horizontal, 20)
                        .frame(minHeight: 48)
                        .background(Theme.primary, in: Capsule())
                }
                .buttonStyle(.plain)
                .padding(.top, 8)
                .accessibilityIdentifier("shelf.scan")
            }
            .padding(.horizontal, 32)
            if let e = store.loadError {
                Button { Task { await store.load(force: true) } } label: {
                    Text(L("もう一度試す")).scaledFont(size: 15, weight: .semibold)
                }
                .padding(.top, 14)
                .accessibilityHint(e)
            }
            Spacer(minLength: 40)
            ShelfBoard(material: material).padding(.bottom, router.barRoom(140, rail: 60))
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// A book lifts a little while it is pressed.
struct LiftStyle: ButtonStyle {
    let lift: CGFloat
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .offset(y: configuration.isPressed ? -lift : 0)
            .animation(.spring(response: 0.3, dampingFraction: 0.7), value: configuration.isPressed)
    }
}

/// What the shelf shows under a book: its title, how many words, how many learned (with the bar) and the 聽寫 day.
struct BookLabel: View {
    let book: Book
    let progress: BookProgress
    let details: ShelfDetails
    let material: ShelfMaterial
    let compact: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            if details.title {
                Text(book.title)
                    .scaledFont(size: 12.5, weight: .bold)
                    .foregroundStyle(material.ink)
                    .lineLimit(1)
            }
            if !compact {
                let meta = metaParts
                if !meta.isEmpty {
                    Text(meta.joined(separator: " · "))
                        .scaledFont(size: 12.5, monospacedDigit: true)
                        .foregroundStyle(material.subInk)
                        .lineLimit(1)
                }
                if details.progress {
                    GeometryReader { g in
                        ZStack(alignment: .leading) {
                            Capsule().fill(Color.gray.opacity(0.3))
                            Capsule().fill(Color(hex: 0x34C759)).frame(width: g.size.width * progress.learnedShare)
                        }
                    }
                    .frame(height: 3)
                    .padding(.top, 3)
                }
                if details.exam, let day = book.examDate, day >= Calendar.current.startOfDay(for: Date()) {
                    Label(L("聽寫 \(Self.dayText(day))"), systemImage: "calendar")
                        .labelStyle(.titleAndIcon)
                        .scaledFont(size: 12, weight: .bold)
                        .foregroundStyle(material.examInk)
                        .lineLimit(1)
                        .padding(.top, 2)
                }
            }
        }
        .accessibilityElement(children: .combine)
    }

    /// 「38語 · 覚えた 24%」, as the panel's 表示 asks.
    private var metaParts: [String] {
        var out: [String] = []
        if details.count { out.append(L("\(progress.words)語")) }
        if details.progress { out.append(L("覚えた \(progress.learnedPercent)%")) }
        return out
    }

    static func dayText(_ d: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: L10n.lang)
        f.timeZone = TimeZone(identifier: "Asia/Taipei")
        f.setLocalizedDateFormatFromTemplate("MMMd")
        return f.string(from: d)
    }
}
