import SwiftUI
import MapKit

enum DexMode: String, CaseIterable, Identifiable {
    /// The prototype's #dxSeg: カード (slide) / 地図 / ギャラリー (category shadows) / リスト.
    case cover, map, grid, list
    var id: String { rawValue }
    var label: String {
        switch self {
        case .cover: L("カード")
        case .map: L("地図")
        case .grid: L("ギャラリー")
        case .list: L("リスト")
        }
    }
}

enum DexFilterMenu { case category, day }

/// White rounded dropdown panel that drops under a filter pill (dex.tsx popover).
struct DexDropdown<Content: View>: View {
    var width: CGFloat = 250
    @ViewBuilder let content: Content

    var body: some View {
        ScrollView {
            VStack(spacing: 2) { content }
                .padding(8)
        }
        .scrollIndicators(.visible)
        .frame(width: width)
        .frame(maxHeight: 340)
        .fixedSize(horizontal: false, vertical: true)
        .background(Theme.card, in: .rect(cornerRadius: 22, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).stroke(Theme.border, lineWidth: 1))
        .shadow(color: .black.opacity(0.14), radius: 22, y: 10)
        .transition(.scale(scale: 0.92, anchor: .top).combined(with: .opacity))
    }
}

struct DexDropdownRow: View {
    let title: String
    let count: Int?
    let isSelected: Bool
    var monospaced: Bool = false
    var icon: String? = nil
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: icon ?? "checkmark")
                    .scaledFont(size: 13, weight: .semibold)
                    .foregroundStyle(icon == nil ? Theme.primary : Theme.muted)
                    .opacity(isSelected || icon != nil ? 1 : 0)
                    .frame(width: 18)
                Text(title)
                    .scaledFont(size: 15, weight: isSelected ? .semibold : .regular, monospacedDigit: true)
                    .foregroundStyle(Theme.foreground)
                    .lineLimit(1)
                Spacer(minLength: 8)
                if let count {
                    Text("\(count)").scaledFont(size: 13, monospacedDigit: true).foregroundStyle(Theme.muted)
                }
            }
            .padding(.horizontal, 12)
            .frame(minHeight: 44)
            .background(isSelected ? Theme.secondary : .clear, in: .rect(cornerRadius: 14, style: .continuous))
            .contentShape(.rect)
        }
        .buttonStyle(PressableStyle(scale: 0.98))
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

struct DexView: View {
    @Environment(DexStore.self) private var dex
    @Environment(AppRouter.self) private var router

    /// The slide dex first (owner 2026-10-16: 「図鑑を開いたらスライドの図鑑」); a landing still opens the gallery.
    @State private var mode: DexMode

    /// A catch landing opens straight on the gallery: built first as the slide dex and switched on appearing, the
    /// landing paid for the cover flow (and its sound engine starting) as the page rose (owner 2026-10-20: the add to
    /// 図鑑 stuttered).
    ///
    /// `warming`: built ahead of a catch's landing, unseen under the camera screen (`AppRouter.dexWarm`): the gallery's
    /// cards first, its squares once the page stands where the word will land (`warm`).
    init(startInGallery: Bool = false, warming: Bool = false) {
        var start: DexMode = startInGallery ? .grid : .cover
        #if DEBUG
        if let m = StoreShot.dexMode.flatMap(DexMode.init(rawValue:)) { start = m }
        #endif
        _mode = State(initialValue: start)
        _warmSquares = State(initialValue: !warming)
    }

    /// Opened on one view (the previews of each).
    init(start: DexMode) {
        _mode = State(initialValue: start)
        _warmSquares = State(initialValue: true)
    }
    /// False from a page built ahead (`warming`) until it has been put where the word will land: the gallery's cards
    /// stand without their squares meanwhile. Only ever looked at while the page is unseen (`showsSquares`).
    @State private var warmSquares: Bool
    /// One of the dex's 20 categories (DexCatalog), or nil for all.
    @State private var categoryFilter: Int?
    @State private var dayFilter: Date?
    @State private var query: String = ""
    @State private var showCalendar: Bool = false
    @State private var openMenu: DexFilterMenu?
    /// The header's height (the content starts under it). It starts at the height the header last had (the page is
    /// built anew each time the tab opens: from a fixed 120 the gallery was drawn, then moved, as a catch's page rose).
    @State private var headerHeight: CGFloat = DexGalleryMetrics.headerHeight
    /// The landing word while its light is on the way: first the gallery as before the catch, then the room made
    /// for it (its waiting square at its place by No.). Cleared the moment it lands: the square becomes the word.
    @State private var galleryHold: DexBook.Hold?
    /// The gallery's cards as last built (`gallery`), reused while what they are built from is the same.
    @State private var galleryMemo = DexGalleryMemo()
    /// The gallery slot being landed on / pointed at (frame reporting, fillIn). Gone again once the landing is over.
    @State private var focus: DexGalleryFocus?
    /// Film v6: after a catch lands, its NEW badge, its category's rolling count and the next shadow's ring (kept
    /// until the 図鑑 is left).
    @State private var marks: DexLandingMarks?
    /// Film v6: the micro shake of the gallery at the impact: `shake` goes up by one over .35 s from `shakeBase`.
    @State private var shake: CGFloat = 0
    @State private var shakeBase: CGFloat = -1
    @Environment(\.appReduceMotion) private var reduceMotion

    private var lang: String { NativeAPI.targetLanguage }

    private var categoryCounts: [(no: Int, count: Int)] {
        var counts: [Int: Int] = [:]
        for s in dex.stickers { counts[DexBook.category(of: s, lang: lang), default: 0] += 1 }
        return counts.map { ($0.key, $0.value) }.sorted {
            $0.count != $1.count ? $0.count > $1.count : $0.no < $1.no
        }
    }

    /// A dex category's emoji and name, for the filter pill and its menu.
    private func categoryTitle(_ no: Int) -> String {
        let emoji = DexCatalog.withOther.first { $0.no == no }?.emoji ?? "✨"
        return "\(emoji) \(DexCatalog.label(no))"
    }

    private var dayCounts: [(day: Date, count: Int)] {
        let cal = Calendar.current
        var counts: [Date: Int] = [:]
        for s in dex.stickers { counts[cal.startOfDay(for: s.takenAt), default: 0] += 1 }
        return counts.map { ($0.key, $0.value) }.sorted { $0.day > $1.day }
    }

    private var filtered: [Sticker] { dex.stickers.filter(matchesFilters) }

    /// The map's pins: every word, and every time a word was photographed again — on the day and at the place it was
    /// taken (owner 2026-10-30: 「もう一度撮るとその日の図鑑のマップ上に表示されてない」).
    private var mapStickers: [Sticker] { filtered + dex.albumEncounters.filter(matchesFilters) }

    /// The search, category and day narrowing the words.
    private func matchesFilters(_ s: Sticker) -> Bool {
        let q = query.trimmingCharacters(in: .whitespaces)
        if let categoryFilter, DexBook.category(of: s, lang: lang) != categoryFilter { return false }
        if let dayFilter, !Calendar.current.isDate(s.takenAt, inSameDayAs: dayFilter) { return false }
        if !q.isEmpty {
            let w = s.word
            let hay = [w?.headword, w?.readingZhuyin, w?.pinyin, w?.meaningJa].compactMap { $0 }.joined(separator: " ")
            if !hay.localizedStandardContains(q) { return false }
        }
        return true
    }

    /// The header's count held back during a catch's landing (film v6: it rolls after the impact).
    private var headerLag: Int {
        guard let l = router.landing, !l.alreadyCaught, l.ticks < 2 else { return 0 }
        return galleryMemo.wordLag(dex.stickers, version: dex.stickersVersion, lang: lang, without: l.stickerId)
    }

    /// The gallery's squares are drawn. Always, except on a page built ahead and not yet put where the word will land
    /// (`warmSquares`) — and only while that page is unseen: on the 図鑑's tab, or with a landing on, they are there.
    private var showsSquares: Bool {
        warmSquares || router.tab == .dex || router.landing != nil || router.dexWarm == nil
    }

    /// The landing slot with the sticker's anticipation and hit times (film v6: its silhouette tints blue).
    private var shownFocus: DexGalleryFocus? {
        guard var f = focus, let l = router.landing, l.star.image != nil else { return focus }
        f.anticipAt = l.anticipAt
        f.impactAt = l.impactAt
        return f
    }

    /// The landing marks with the category's count held back until it rolls (impact + .3).
    private var shownMarks: DexLandingMarks? {
        guard var m = marks else { return nil }
        m.countLag = (router.landing?.ticks ?? 3) < 1 ? 1 : 0
        return m
    }

    /// A search, category or date is narrowing the words (the same test as `filtered`).
    private var isFiltering: Bool {
        categoryFilter != nil || dayFilter != nil || !query.trimmingCharacters(in: .whitespaces).isEmpty
    }

    var body: some View {
        NavigationStack {
            ZStack(alignment: .top) {
                if mode == .cover { DexGalleryBackdrop() } else { AppBackground() }
                content
                if openMenu != nil {
                    Color.black.opacity(0.001)
                        .ignoresSafeArea()
                        .onTapGesture { closeMenu() }
                }
                header
            }
            .toolbar(.hidden, for: .navigationBar)
            .sheet(isPresented: $showCalendar) {
                NavigationStack {
                    ScrollView {
                        DexCalendarView(stickers: dex.stickers, selectedDay: $dayFilter) { s in
                            showCalendar = false
                            router.detailSticker = s
                        }
                        .padding(16)
                    }
                    .navigationTitle(L("日付"))
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        if dayFilter != nil {
                            ToolbarItem(placement: .topBarLeading) {
                                Button(L("すべて")) { dayFilter = nil; showCalendar = false }
                            }
                        }
                        ToolbarItem(placement: .topBarTrailing) { Button(L("閉じる")) { showCalendar = false } }
                    }
                }
                .presentationDetents([.medium, .large])
                .presentationBackground(Theme.background)
            }
        }
        // A landing (card catch, re-encounter, a catch from elsewhere) always opens the gallery.
        .onAppear { if router.landing != nil || router.landingStickerId != nil { showGallery() } }
        .onChange(of: router.landing?.stickerId) { _, id in if id != nil { showGallery() } }
        .onChange(of: router.landingStickerId) { _, id in if id != nil { showGallery() } }
        .onChange(of: mode) { _, m in
            // The first tour: the card explains the view that is open (owner 2026-11-08: the map's card showed while the
            // cards were still open, and the gallery's over the map). Any view the learner switches to, in any order,
            // brings its own card; the learner looks and touches freely (the dim takes no taps).
            if [.dexCover, .dexMap, .dexGrid].contains(router.tour), let step = Self.tourStep(for: m), step != router.tour {
                withAnimation(.spring(response: 0.4, dampingFraction: 0.88)) { router.tour = step }
            }
            // Switching views redraws the gallery (`renderDex`): the landing's focus goes.
            guard router.landing == nil else { return }
            focus = nil
        }
        // The first tour starts on the slide dex (カード), whatever view was open last. Each of its dex steps shows its own
        // view (カード, 地図, ギャラリー, the shadows in the gallery) and lights the button of the next, so 「次へ」, 「戻る」
        // (2026-11-07) and skipping all show the view the card explains.
        .onChange(of: router.tour) { _, step in syncTourView(step) }
        // Back on this tab in the middle of the guide (「戻る」 from the review to the shadows): the same view.
        .onAppear { syncTourView(router.tour) }
    }

    /// The view a dex step of the guide is shown on (`DexView.onChange(of: router.tour)`).
    private func syncTourView(_ step: TourStep) {
        switch step {
        case .dexCover: if mode != .cover { mode = .cover }
        case .dexMap: if mode != .map { mode = .map }
        case .dexGrid, .dexShadow, .dexOpen: if mode != .grid { mode = .grid }
        default: break
        }
    }

    /// The guide's step that explains a view (the list has none: the card stays as it is).
    static func tourStep(for mode: DexMode) -> TourStep? {
        switch mode {
        case .cover: .dexCover
        case .map: .dexMap
        case .grid: .dexGrid
        default: nil
        }
    }

    /// `S.view = "grid"`: the gallery, unfiltered.
    private func showGallery() {
        categoryFilter = nil
        dayFilter = nil
        query = ""
        openMenu = nil
        mode = .grid
    }

    // MARK: Header (the prototype's `.dex-head`: 図鑑, progress, #dxSeg)

    private var header: some View {
        VStack(spacing: 10) {
            // .dex-head: h2 24 pt 900 + .dex-prog 12 pt 600 #5C646F; the round buttons on the right
            // 図鑑｜単語帳 (owner 2026-11-28: the wordbooks are the tab's other side, switched at its top). A row of its own:
            // beside the view buttons it ran out of room in English and Spanish.
            DexBookSwitch(books: false)
                .frame(maxWidth: .infinity, alignment: .leading)
            HStack(alignment: .center, spacing: 10) {
                VStack(alignment: .leading, spacing: 0) {
                    // N枚 counts words (one per headword, like the prototype's S.dex), not stickers. During a catch's
                    // landing it still shows the dex before it until it rolls (film v6: impact + .42). No 影 count any
                    // more (owner 2026-10-20: 「図鑑の影の数字は消して」).
                    Text(L("\(galleryMemo.wordCount(dex.stickers, version: dex.stickersVersion, lang: lang) - headerLag)枚"))
                        .scaledFont(size: 12, weight: .semibold)
                        .foregroundStyle(Theme.muted)
                        .contentTransition(.numericText())
                        // Large text on a small iPhone: wrap instead of cutting the counts off.
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .layoutPriority(1)
                Spacer(minLength: 0)
                DexModeSegment(mode: $mode) { m in
                    // Every kind of view opens like a tab: the same pon and tap as the tab bar (owner 2026-10-16).
                    SoundService.shared.pon(open: true)
                    withAnimation(.spring(response: 0.38, dampingFraction: 0.8)) { mode = m }
                }
            }
            .padding(.horizontal, 2)
            // The app's own search and filters (not in the prototype), in every view — the gallery too, which
            // follows them (owner 2026-10-11: 「図鑑のすべての種類で上の検索バー、カテゴリー、日付の選択欄を表示して。」).
            filterRow
                .zIndex(1)
        }
        .padding(.horizontal, 16)
        .padding(.top, 4)
        .padding(.bottom, 10)
        .background {
            // Solid behind the title and progress line, fading out only in a strip below the header — scrolled
            // category cards must not show through 「図鑑」 (the prototype's head sits outside the scroll).
            Rectangle().fill(.regularMaterial)
                .mask(LinearGradient(stops: [.init(color: .black, location: 0), .init(color: .black, location: 0.86),
                                             .init(color: .black.opacity(0), location: 1)],
                                     startPoint: .top, endPoint: .bottom))
                .padding(.bottom, -18)
                .ignoresSafeArea(edges: .top)
        }
        .onGeometryChange(for: CGFloat.self) { proxy in
            proxy.size.height
        } action: { h in
            UITestTrace.geometry("dex.header", "\(h) was \(headerHeight)")
            DexGalleryMetrics.headerHeight = h
            if router.landing != nil || router.dexWarm != nil {
                // A measurement, never a movement: inside the animation of a catch's page rising, the gallery under the
                // header would glide to its place, the whole page moved on each frame of it.
                var still = Transaction()
                still.disablesAnimations = true
                withTransaction(still) { headerHeight = h }
            } else {
                headerHeight = h
            }
        }
    }

    /// Search, category and date. One row while the pills fit at their full width beside a search field that
    /// still has room to type; otherwise (a long category picked, English, large text) the search field gets
    /// its own row and the pills go on the row under it. The pills are never cut short: in one row they used
    /// to get half of it and showed 「カテゴ…」 (owner 2026-10-11: 「カテゴリーの文字が見切れないように調整して」).
    private var filterRow: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) {
                searchField
                    .frame(minWidth: 120, idealWidth: 150, maxWidth: .infinity)
                filterPills(stretch: false)
                    .fixedSize(horizontal: true, vertical: false)
            }
            VStack(spacing: 8) {
                searchField
                filterPills(stretch: true)
            }
        }
    }

    /// The category and date pills. `stretch`: the two-row layout, where the category pill takes all the row
    /// the date pill leaves (a long category name keeps its room) and the menus open from the row's outer
    /// edges, so they always stay on screen.
    private func filterPills(stretch: Bool) -> some View {
        HStack(spacing: 8) {
            Button { toggleMenu(.category) } label: {
                pill(categoryFilter.map { categoryTitle($0) } ?? L("カテゴリー"),
                     active: categoryFilter != nil, open: openMenu == .category, stretch: stretch)
            }
            .buttonStyle(PressableStyle(scale: 0.95))
            .overlay(alignment: stretch ? Alignment.topLeading : Alignment.topTrailing) {
                if openMenu == .category { categoryMenu.offset(x: stretch ? 0 : 30, y: 52) }
            }
            .zIndex(openMenu == .category ? 2 : 0)
            Button { toggleMenu(.day) } label: {
                pill(dayFilter.map { JPDate.mmdd($0) } ?? L("日付"), active: dayFilter != nil, open: openMenu == .day)
            }
            .buttonStyle(PressableStyle(scale: 0.95))
            .fixedSize(horizontal: true, vertical: false)  // short (日付 / 10/11): always whole
            .overlay(alignment: .topTrailing) {
                if openMenu == .day { dayMenu.offset(y: 52) }
            }
            .zIndex(openMenu == .day ? 2 : 0)
        }
    }

    private var searchField: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").foregroundStyle(Theme.muted)
            // Just 「検索」 (owner 2026-10-11: 「検索バーのなかに検索とだけ書いて」).
            TextField("", text: $query, prompt: Text(L("検索")).foregroundStyle(Theme.muted))
                .scaledFont(size: 16)
                .foregroundStyle(Theme.foreground)
                .submitLabel(.search)
            if !query.isEmpty {
                Button { query = "" } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(Theme.muted)
                        .frame(width: 44, height: 44)  // HIG: 44pt to tap
                        .contentShape(Rectangle())
                }
                .padding(.horizontal, -6)  // same look as the old 32pt frame; only the hit area grows
                .accessibilityLabel(L("検索を消す"))
            }
        }
        .padding(.horizontal, 14)
        .frame(minHeight: 46)
        .background(Theme.card, in: Capsule())
        .overlay(Capsule().stroke(Theme.border, lineWidth: 1))
    }

    // MARK: Filter dropdowns

    private func toggleMenu(_ menu: DexFilterMenu) {
        Haptics.selection()
        withAnimation(.spring(response: 0.3, dampingFraction: 0.82)) { openMenu = openMenu == menu ? nil : menu }
    }

    private func closeMenu() {
        withAnimation(.easeOut(duration: 0.18)) { openMenu = nil }
    }

    private var categoryMenu: some View {
        DexDropdown {
            // Every category (すべて and その他 too) opens like a tab: the same pon and tap as the tab bar (owner
            // 2026-10-16).
            DexDropdownRow(title: L("すべて"), count: nil, isSelected: categoryFilter == nil) {
                pick(pon: true) { categoryFilter = nil }
            }
            ForEach(categoryCounts, id: \.no) { item in
                DexDropdownRow(title: categoryTitle(item.no), count: item.count, isSelected: categoryFilter == item.no) {
                    pick(pon: true) { categoryFilter = item.no }
                }
            }
        }
    }

    private var dayMenu: some View {
        DexDropdown(width: 200) {
            DexDropdownRow(title: L("すべての日"), count: nil, isSelected: dayFilter == nil) {
                pick { dayFilter = nil }
            }
            ForEach(dayCounts, id: \.day) { item in
                let selected = dayFilter.map { Calendar.current.isDate($0, inSameDayAs: item.day) } ?? false
                DexDropdownRow(title: JPDate.mmdd(item.day), count: item.count, isSelected: selected, monospaced: true) {
                    pick { dayFilter = item.day }
                }
            }
            Divider().padding(.vertical, 4)
            DexDropdownRow(title: L("カレンダーで選ぶ"), count: nil, isSelected: false, icon: "calendar") {
                closeMenu()
                showCalendar = true
            }
        }
    }

    /// `pon`: the tab bar's pon and tap instead of the selection tap.
    private func pick(pon: Bool = false, _ change: () -> Void) {
        if pon { SoundService.shared.pon(open: true) } else { Haptics.selection() }
        withAnimation(.snappy) {
            change()
            openMenu = nil
        }
    }

    private func pill(_ text: String, active: Bool, open: Bool, stretch: Bool = false) -> some View {
        HStack(spacing: 4) {
            Text(text).lineLimit(1)
            Image(systemName: "chevron.down").scaledFont(size: 10, weight: .semibold)
                .rotationEffect(.degrees(open ? 180 : 0))
        }
        .scaledFont(size: 14, weight: .medium)
        .foregroundStyle(active ? .white : Theme.foreground)
        .padding(.horizontal, 12)
        .frame(maxWidth: stretch ? CGFloat.infinity : nil, minHeight: 44)
        .background(active ? AnyShapeStyle(Theme.primary) : AnyShapeStyle(Theme.secondary), in: Capsule())
    }

    // MARK: Content

    @ViewBuilder
    private var content: some View {
        if let err = dex.loadError, dex.stickers.isEmpty {
            VStack(spacing: 12) {
                Label(err, systemImage: "wifi.exclamationmark").foregroundStyle(Theme.foreground)
                Button(L("もう一度読み込む")) { Task { await dex.load() } }.foregroundStyle(Theme.primary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if dex.isLoading && !dex.hasLoaded {
            ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if mode == .grid && !(isFiltering && dex.hasLoaded && filtered.isEmpty) {
            // The gallery always shows its shadows, even before the first catch (prototype renderDex grid) —
            // unless a search or filter is on: then only the words that match, and when none does, the same
            // empty state as the other views.
            gallery
        } else if dex.hasLoaded && filtered.isEmpty {
            EmptyDexView(isFiltered: isFiltering,
                         onCamera: { router.tab = .camera },
                         onClearFilters: {
                             withAnimation(.snappy) {
                                 categoryFilter = nil
                                 dayFilter = nil
                                 query = ""
                             }
                         })
                .padding(.top, headerHeight + 12)
        } else {
            switch mode {
            // The cards get their words without the extras (`forCards`); the word page opens on the full sticker.
            case .cover:
                DexCoverFlow(stickers: filtered.map(\.forCards)) { router.detailSticker = dex.sticker(id: $0.id) ?? $0 }
                    .padding(.top, headerHeight)
            // A photo taken again opens its word's page.
            case .map: DexMapView(stickers: mapStickers, topCover: headerHeight) { router.detailEncounterId = dex.albumEncounterId($0); router.detailSticker = dex.albumOwner($0) }
            case .grid: gallery
            case .list: list
            }
        }
    }

    // MARK: ギャラリー (category shadows)

    private var gallery: some View {
        // The No. always come from the whole dex: narrowing the words never renumbers them. Built again only when the
        // words, the hold or the filters change: a catch's landing redraws this page at its anticipation, launch,
        // impact and each rolling count, and each time every sticker was sorted and numbered (with a read of the saved
        // numbers) and the twenty cards built anew — at the moment the sticker set off (owner 2026-11-25: 「図鑑に追加
        // するアニメーションもカクカクしてる」).
        let key = galleryKey(hold: galleryHold)
        let sections = galleryMemo.sections(for: key) { buildGallery(hold: galleryHold) }
        let shown = shownFocus
        return ScrollViewReader { proxy in
            ScrollView {
                // .dex-body: padding 4 18 40 (each .dcat adds its 12 pt margin on top)
                // Each card is drawn again only when its own squares, its focus or its marks change (`stamps`): the
                // landing's focus and marks go to the card their square is in (−1: in no card yet, held back).
                DexGallery(sections: sections, stamps: galleryMemo.stamps, focus: shown,
                           focusCategory: shown.map { galleryMemo.places[$0.id] ?? -1 },
                           calm: reduceMotion, marks: shownMarks, squares: showsSquares,
                           onTargetFrame: { frame in router.landing?.target = frame },
                           onOpen: { router.openDetail($0, zoom: true) })
                    .padding(.top, max(0, headerHeight - 8))
                    .padding(.horizontal, 18)
                    .padding(.bottom, router.barRoom(120, rail: 28))
                    .modifier(DexImpactShake(t: shake, base: shakeBase))
            }
            .scrollIndicators(.hidden)
            .refreshable { await dex.load() }
            .onAppear { takeLanding(proxy) }
            // Built ahead under the camera screen while a catch's GET moment plays: put where the word will land.
            .task(id: router.dexWarm) { await warm(proxy) }
            // The first tour: the word it caught is brought into view for the shadows' card and its tap.
            .task(id: router.tour) {
                guard router.tour == .dexShadow || router.tour == .dexOpen, let id = router.tourStickerId else { return }
                try? await Task.sleep(for: .milliseconds(250))
                await scroll(to: id, proxy: proxy)
            }
            .onChange(of: router.landing?.stickerId) { old, new in
                // The landing's provisional entry was saved and got its real id: the hold (and the room made in
                // it) and the focused slot follow it (the slot is redrawn at the same place, its fill animation
                // keeps its start time).
                if let old, let new, old != new {
                    if let h = galleryHold, h.stickerId == old {
                        galleryHold = DexBook.Hold(stickerId: new, room: h.room)
                    }
                    if var f = focus, f.id == old {
                        f.id = new
                        focus = f
                    }
                    if var m = marks, m.newId == old {
                        m.newId = new
                        marks = m
                    }
                }
                if let old, new == nil { releaseHold(of: old) }
                takeLanding(proxy)
            }
            .onChange(of: router.landingStickerId) { _, _ in takeLanding(proxy) }
            .onChange(of: router.landing?.handoffAt) { _, at in
                // The sticker has settled in its square: the square shows its own picture (the sticker fades over it),
                // and the square is an ordinary one again a moment later.
                guard at != nil, var f = focus, f.hidden else { return }
                f.hidden = false
                focus = f
                let id = f.id
                Task {
                    try? await Task.sleep(for: .milliseconds(400))
                    if let now = focus, now.id == id, !now.hidden, now.fillStart == nil { focus = nil }
                }
            }
            .onChange(of: router.landing?.fillStart) { _, start in
                // pon! — addEntry + renderDex: the hold goes and the word's waiting square (the room made before the
                // flight) becomes the word in place — nothing else moves — and fills, centred.
                guard let start, let l = router.landing else { return }
                galleryHold = nil
                let id = landingSlot(l)
                let sticker = l.star.image != nil
                // A sticker settles in the square on Core Animation's clock (`LandingLayers`): the square's own picture
                // waits under it, unanimated, and shows when the sticker hands over (`handoffAt` below).
                focus = DexGalleryFocus(id: id, fillStart: sticker ? nil : start, hidden: sticker)
                if sticker, let s = dex.sticker(id: id) {
                    // Film v6: the NEW badge, the rolling count, the next shadow's ring; the gallery shakes. A
                    // re-encounter: the same shake, no badge or count (the word was caught before).
                    marks = DexLandingMarks(newId: id, category: DexBook.category(of: s, lang: lang), impact: start,
                                            again: l.alreadyCaught)
                    if !reduceMotion {
                        shakeBase = shake
                        withAnimation(.linear(duration: 0.35)) { shake += 1 }
                    }
                }
                Task {
                    // The square is where the sticker landed (the room was made before the flight): scrolled only when
                    // it is off screen. `scroll` centres the category card first, a jump at the very moment of impact.
                    let onScreen = l.target.map { $0.maxY > 0 && $0.minY < l.screen.height } ?? false
                    if !onScreen { await scroll(to: id, proxy: proxy) }
                    // one more frame so the slot reports its new frame before the burst
                    try? await Task.sleep(for: .milliseconds(16))
                    l.settled = true
                    // The fill-in (.9 s) has played: the square is an ordinary one again (owner 2026-10-11:
                    // 「単語をキャッチしたてのとき、青表示しないで、普通に切り抜きの画像だけでいい」).
                    try? await Task.sleep(for: .seconds(1))
                    if focus?.fillStart == start { focus = nil }
                }
            }
        }
    }

    /// What the gallery's cards are built from (`DexGalleryMemo`).
    private func galleryKey(hold: DexBook.Hold?) -> DexGalleryMemo.Key {
        DexGalleryMemo.Key(version: dex.stickersVersion, count: dex.stickers.count, lang: lang,
                           uid: SupabaseClient.shared.userId, reader: L10n.lang, hold: hold,
                           category: categoryFilter, day: dayFilter, query: query)
    }

    private func buildGallery(hold: DexBook.Hold?) -> [DexSection] {
        gallerySections(numbers: DexNumbering.assign(dex.stickers, lang: lang, uid: SupabaseClient.shared.userId), hold: hold)
    }

    /// The gallery's category cards. While a search or filter is on, they are built from the matching words
    /// only, without shadows (a word not caught yet matches no search) and without the categories left empty —
    /// like the web (`dexSections` with `shadows: false`). The gallery used to ignore the filters (owner
    /// 2026-10-11: 「図鑑の一覧にそれない」). DexBook builds the cards as ever; the shadows are dropped here.
    private func gallerySections(numbers: [String: Int], hold: DexBook.Hold?) -> [DexSection] {
        guard isFiltering else {
            return DexBook.sections(stickers: dex.stickers, numbers: numbers, lang: lang, hold: hold)
        }
        let held = hold?.stickerId
        let all = DexBook.sections(stickers: filtered, numbers: numbers, lang: lang, hold: hold)
        return all.compactMap { (sec: DexSection) -> DexSection? in
            // Caught words only — and a landing word on its way (a landing clears the filters, so only a guard).
            let slots = sec.slots.filter { (slot: DexSlot) -> Bool in
                if case .caught = slot.kind { return true }
                return slot.id == held
            }
            guard !slots.isEmpty else { return nil }
            return DexSection(category: sec.category, slots: slots, caughtCount: sec.caughtCount)
        }
    }

    /// A card-catch landing: hold the word back (the gallery as before the catch), centre the page on its place by
    /// No. (the prototype sets `scrollTop` at once), then make room for it (`makeRoom`); CatchLandingController flies
    /// the star there once the room is made. A re-encounter's landing: centre the word's own square, no hold.
    /// Without a landing controller (`landingStickerId`): centre the word and pop its slot.
    private func takeLanding(_ proxy: ScrollViewProxy) {
        // A landing that ended without its pon (cut short by `CatchLanding.longest`, e.g. the app was suspended
        // mid-flight) while this page was away: its word is not held back any longer.
        if router.landing == nil, let held = galleryHold?.stickerId { releaseHold(of: held) }
        if router.landing != nil, !warmSquares { warmSquares = true }
        if let l = router.landing, l.fillStart == nil {
            let id = landingSlot(l)
            if l.alreadyCaught {
                guard focus?.id != id else { return }
                focus = DexGalleryFocus(id: id, fillStart: nil)
                Task {
                    await bringInView(for: l, proxy: proxy)
                    l.roomReady = true
                }
            } else if galleryHold?.stickerId != id {
                // Reduce Motion (or a gallery drawn again mid-flight): the room is there from the start.
                let room = l.roomReady || reduceMotion
                galleryHold = DexBook.Hold(stickerId: id, room: room)
                focus = DexGalleryFocus(id: id, fillStart: nil)
                let anchor = room ? id : roomAnchor(for: id)
                Task {
                    await scroll(to: anchor, proxy: proxy, word: id)
                    if !room { await makeRoom(for: l) }
                    await bringInView(for: l, proxy: proxy)
                    // The 図鑑 as it will be after the hit (the word in its square), built now while the sticker still
                    // waits: at the hit the page only swaps it in (owner 2026-11-27: the add to 図鑑 stood still there).
                    if router.landing === l, l.fillStart == nil {
                        galleryMemo.prepare(galleryKey(hold: nil)) { buildGallery(hold: nil) }
                    }
                    l.roomReady = true
                }
            }
        } else if router.landing == nil, let id = router.landingStickerId {
            router.landingStickerId = nil
            galleryHold = nil
            focus = nil
            Task {
                await scroll(to: id, proxy: proxy)
                try? await Task.sleep(for: .milliseconds(200))
                let start = CCClock.now
                focus = DexGalleryFocus(id: id, fillStart: start)
                SoundService.shared.play(.landBounce)
                HapticPatterns.shared.land()
                // Only for the pop: no mark left on the square afterwards (owner 2026-10-11).
                try? await Task.sleep(for: .seconds(1))
                if focus?.fillStart == start { focus = nil }
            }
        }
    }

    /// A page built ahead of a catch's landing (`AppRouter.dexWarm`, set by the GET moment once its headline has
    /// settled): unseen under the camera screen, it is put where the word will land — its category's card in the
    /// middle, then the square its own will open beside — and only then are its squares built (`warmSquares`), the
    /// ones the landing shows. Building the page was the stall between the GET moment and the 図鑑 (owner 2026-11-25:
    /// 「止まらないようにして」): the header, twenty cards and a screenful of squares with their readings, laid out
    /// several times over, in the very frames the GET screen faded and the page rose; then the scroll to the word's
    /// place built a second screenful. Here it happens while the sticker only floats on its stage. The landing itself
    /// (`takeLanding`) goes on from wherever this got to.
    private func warm(_ proxy: ScrollViewProxy) async {
        guard let w = router.dexWarm, router.landing == nil, router.tab != .dex, mode == .grid else { return }
        // A frame for the cards to stand at their heights (known before any square is built).
        try? await Task.sleep(for: .milliseconds(40))
        guard !Task.isCancelled, router.dexWarm == w, router.landing == nil else { return }
        let place = warmPlace(w)
        UITestTrace.log("dex warm \(w.headword) category=\(place.category) square=\(place.slot ?? "-")")
        proxy.scrollTo("dexcat-\(place.category)", anchor: .center)
        warmSquares = true
        guard let slot = place.slot else { return }
        try? await Task.sleep(for: .milliseconds(30))
        guard !Task.isCancelled, router.dexWarm == w, router.landing == nil else { return }
        proxy.scrollTo(slot, anchor: .center)
    }

    /// Where a word about to be caught will land: its category's card, and the square that stands at its place by No.
    /// now (as `roomAnchor` finds it once the word is in the dex). A re-encounter: its word's own square.
    private func warmPlace(_ w: DexWarm) -> (category: Int, slot: String?) {
        if let id = w.ownedStickerId, let s = dex.sticker(id: id) {
            let key = DexCatalog.norm(s.word?.headword ?? "", lang: lang)
            let square = key.isEmpty ? nil : DexBook.words(dex.stickers, lang: lang).first {
                DexCatalog.norm($0.word?.headword ?? "", lang: lang) == key
            }
            let shown = square ?? s
            return (DexBook.category(of: shown, lang: lang), shown.id)
        }
        let item = DexCatalog.item(headword: w.headword, lang: lang)
        let category = item?.category ?? DexCatalog.category(forKey: w.categoryKey)
        let slots = galleryMemo.current.first { $0.category.no == category }?.slots ?? []
        // A word outside the catalog gets the next free No.: after every word caught, before the shadows.
        let no = item?.baseNo ?? Int.max
        let at = slots.first { slot in
            guard case .caught(_) = slot.kind else { return true }
            return (slot.no ?? Int.max) > no
        }
        return (category, at?.id ?? slots.last?.id)
    }

    /// The landing of `stickerId` ended. Normally its pon (`fillStart`) has already released the hold; when it was
    /// cut short before that, the word would stay hidden in the gallery (its square held back, its room empty)
    /// until the page was drawn anew — so the hold and the waiting focus go here.
    private func releaseHold(of stickerId: String) {
        if galleryHold?.stickerId == stickerId {
            UITestTrace.log("dex hold released without pon \(stickerId)")
            galleryHold = nil
        }
        if let f = focus, f.id == stickerId, f.fillStart == nil { focus = nil }
    }

    /// Owner 2026-10-11 (「事前にもとの古い番号が高い単語の位置を1つ右に移動し、新しい単語はその左に入るようにして」):
    /// as the page comes to rest, the words numbered after the new one move one square to the right (its shadow
    /// fades, the next one comes in) and its square opens at its place; the star leaves when that is done.
    private func makeRoom(for l: CatchLandingController) async {
        try? await Task.sleep(for: .milliseconds(300))
        guard router.landing === l, l.fillStart == nil,
              let hold = galleryHold, hold.stickerId == l.stickerId, !hold.room else { return }
        withAnimation(.spring(response: 0.4, dampingFraction: 0.86)) {
            galleryHold = DexBook.Hold(stickerId: hold.stickerId, room: true)
        }
        // the squares have moved one to the right (the spring settles in about half a second)
        try? await Task.sleep(for: .milliseconds(500))
    }

    /// Scrolls until the landing's square has reported where it is on screen (`CatchLandingController.target`), so
    /// the star never leaves before. The gallery is lazy: a category far down (植物・花 is the 17th) was not built
    /// when the first scroll landed short, its square never reported, and the sticker flew to a fixed point on an
    /// empty part of the page (owner 2026-10-21: 聖誕樹). Tries for about 1.5 s at most.
    ///
    /// The square is looked up again on every try (`landingSlot`): the save finishes during the landing and the word's
    /// provisional id becomes its saved id. A scroll to the old id found nothing and left the page where the first half
    /// of `scroll` put it — its category card's header in the middle, the category above it filling the screen — and
    /// the star flew to where the square had been (owner 2026-10-26: 小籠包 — 飲み物 opened, then 料理・屋台 again).
    private func bringInView(for l: CatchLandingController, proxy: ScrollViewProxy) async {
        for _ in 0..<12 {
            guard router.landing === l else { return }
            // Already on screen (the room was made where the page stands): no scroll — `scroll` passes by the
            // category card's header first, a jump the learner sees.
            if let t = l.target, t.maxY > 0, t.minY < l.screen.height { return }
            let id = landingSlot(l)
            await scroll(to: id, proxy: proxy)
            // a frame or two for the square to be built and report its frame
            try? await Task.sleep(for: .milliseconds(120))
            if let t = l.target, t.maxY > 0, t.minY < l.screen.height { return }
        }
        UITestTrace.log("dex landing: square \(landingSlot(l)) not on screen after scrolling")
    }

    /// The square a landing goes to. A re-encounter's sticker may not be the one its word's square stands for (one
    /// square per word: the newest catch of it), so it lands on its word's square.
    private func landingSlot(_ l: CatchLandingController) -> String {
        guard l.alreadyCaught, let s = dex.sticker(id: l.stickerId) else { return l.stickerId }
        let key = DexCatalog.norm(s.word?.headword ?? "", lang: lang)
        guard !key.isEmpty else { return s.id }
        let square = DexBook.words(dex.stickers, lang: lang).first { DexCatalog.norm($0.word?.headword ?? "", lang: lang) == key }
        return square?.id ?? s.id
    }

    /// The square standing at a held word's place by No. before the room is made (the first word numbered after it,
    /// else the first shadow): the page is centred there while it rises, so the room opens mid-screen.
    private func roomAnchor(for id: String) -> String {
        guard let s = dex.sticker(id: id) else { return id }
        let numbers = DexNumbering.assign(dex.stickers, lang: lang, uid: SupabaseClient.shared.userId)
        let held = DexBook.sections(stickers: dex.stickers, numbers: numbers, lang: lang,
                                    hold: DexBook.Hold(stickerId: id))
        let category = DexBook.category(of: s, lang: lang)
        guard let slots = held.first(where: { $0.category.no == category })?.slots, let last = slots.last else {
            return id
        }
        let no = numbers[id] ?? Int.max
        let at = slots.firstIndex { slot in
            guard case .caught(_) = slot.kind else { return true }
            return (slot.no ?? Int.max) > no
        }
        return at.map { slots[$0].id } ?? last.id
    }

    /// Centre a word's slot: first its category card (the gallery is lazy), then the slot itself. `word`: the
    /// sticker whose category card comes first when `id` is another square of it (a held word's place).
    private func scroll(to id: String, proxy: ScrollViewProxy, word: String? = nil) async {
        await Task.yield()
        if let s = dex.sticker(id: word ?? id) {
            proxy.scrollTo("dexcat-\(DexBook.category(of: s, lang: lang))", anchor: .center)
            try? await Task.sleep(for: .milliseconds(30))
        }
        proxy.scrollTo(id, anchor: .center)
    }

    private var list: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 10) {
                Color.clear.frame(height: max(0, headerHeight - 14))
                // Grouped by the dex's 20 categories, in their order.
                ForEach(DexCatalog.withOther) { cat in
                    let items = filtered.filter { DexBook.category(of: $0, lang: lang) == cat.no }
                    if !items.isEmpty {
                        HStack(spacing: 6) {
                            Text(cat.emoji).scaledFont(size: 17)
                            Text(cat.label).scaledFont(size: 16, weight: .semibold).foregroundStyle(Theme.foreground)
                            Spacer()
                            Text("\(items.count)").scaledFont(size: 13, monospacedDigit: true).foregroundStyle(Theme.muted)
                        }
                        .padding(.top, 6)
                        VStack(spacing: 0) {
                            ForEach(Array(items.enumerated()), id: \.element.id) { i, s in
                                if i > 0 { Divider().padding(.leading, 12) }
                                DexListRow(sticker: s) { router.openDetail(s, zoom: true) }
                            }
                        }
                        .background(Theme.card, in: .rect(cornerRadius: 22, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).stroke(Theme.border, lineWidth: 1))
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.bottom, router.barRoom(120, rail: 28))
        }
        .refreshable { await dex.load() }
    }
}

extension Sticker {
    /// The picture every dex view shows (owner 2026-10-09): the background-removed cut-out wherever the word has
    /// one, else the photo, else the stand-in picture. The word page's tap still opens the original photo.
    nonisolated var dexImagePath: String? { cutoutImageUrl ?? objectImageUrl ?? placeholderImageUrl }
    /// True when `dexImagePath` is the cut-out (drawn whole, with a little air, instead of filling the frame).
    nonisolated var dexShowsCutout: Bool { cutoutImageUrl != nil }
}

/// A dex picture: the cut-out whole (fit, `inset` of air around it, on nothing) or the photo filling its square,
/// rounded by `cornerRadius` (no tile or frame behind either, owner 2026-10-11).
struct DexThumb: View {
    @Environment(DexStore.self) private var dex
    let sticker: Sticker
    var inset: CGFloat = 4
    var preferThumb: Bool = true
    var cornerRadius: CGFloat = 0
    /// Drawn this small at most (points): a copy decoded at that size (`StickerImage.maxPoints`); nil: the picture.
    var maxPoints: CGFloat? = nil

    var body: some View {
        // The same picture the dex grid shows (a file the storage lacks is skipped).
        let pic = dex.dexPicture(of: sticker)
        let path = pic?.path
        if pic?.isCutout == true {
            StickerImage(path: path, url: dex.url(for: path, preferThumb: preferThumb), contentMode: .fit, maxPoints: maxPoints)
                .padding(inset)
        } else {
            Color.clear
                .overlay { StickerImage(path: path, url: dex.url(for: path, preferThumb: preferThumb), contentMode: .fill, maxPoints: maxPoints) }
                .clipShape(.rect(cornerRadius: cornerRadius, style: .continuous))
        }
    }
}

/// A word drawn on one line at its natural size and scaled down (to `minScale`) to fit the width it is given,
/// so a long word (冷氣遙控器) never runs over its neighbour. For plain text `lineLimit(1)` +
/// `minimumScaleFactor` does this; a ruby (zhuyin beside each character) can't shrink that way, so it is
/// measured and scaled as a whole. Past `minScale` the rest is clipped.
struct DexFitWidth<Content: View>: View {
    var minScale: CGFloat
    var alignment: HorizontalAlignment
    let content: Content

    @State private var natural: CGSize = .zero
    @State private var available: CGFloat = 0

    init(minScale: CGFloat = 0.45, alignment: HorizontalAlignment = .leading, @ViewBuilder content: () -> Content) {
        self.minScale = minScale
        self.alignment = alignment
        self.content = content()
    }

    private var scale: CGFloat {
        guard natural.width > 0, available > 0 else { return 1 }
        return max(minScale, min(1, available / natural.width))
    }

    /// A measured size is taken only when it moves by more than this (points). The frame below re-centres the
    /// full-size word in its scaled box, which moves it by a fraction of a point; on a 2x screen (an iPad running this
    /// iPhone app) the word then measured half a point wider or narrower, the box changed by that half point, the word
    /// moved back, and so on without end — about 3,700 layouts a second, the screen frozen for good, as soon as the
    /// 図鑑 drew a card (owner 2026-10-19; DexOpenTests on the iPad simulator, the trace's `fit.natural` going
    /// 88.0 → 88.5 → 88.0 … over 560,000 times). A pixel's worth of rounding (½ pt at 2x, 1 pt at 1x) never gets
    /// past this, and a word's scale never needs it.
    private static var settle: CGFloat { 1.5 }

    /// A measurement taken is never a movement: written inside an animation (a square built while a catch's page rises
    /// or its room opens), the word's scale and box glided to their values — a layout of the square on every frame of
    /// it, for every square built then (owner 2026-11-25: the add to 図鑑 stuttered).
    private static func still(_ write: () -> Void) {
        var t = Transaction()
        t.disablesAnimations = true
        withTransaction(t, write)
    }

    var body: some View {
        let s = scale
        let measured = natural.width > 0
        let boxWidth: CGFloat? = measured ? natural.width * s : nil
        let boxHeight: CGFloat? = measured ? natural.height * s : nil
        content
            .lineLimit(1)
            .fixedSize()
            .onGeometryChange(for: CGSize.self) { proxy in
                proxy.size
            } action: { size in
                guard abs(size.width - natural.width) > Self.settle || abs(size.height - natural.height) > Self.settle else { return }
                UITestTrace.geometry("fit.natural", "\(size) was \(natural) available \(available)")
                Self.still { natural = size }
            }
            .scaleEffect(s)
            // The scaled word's own box (the frame centres the full-size word, and the scale is about its centre).
            .frame(width: boxWidth, height: boxHeight)
            // minWidth 0: always exactly the width offered, never the word's own (which would overflow).
            .frame(minWidth: 0, maxWidth: .infinity, alignment: Alignment(horizontal: alignment, vertical: .center))
            .onGeometryChange(for: CGFloat.self) { proxy in
                proxy.size.width
            } action: { w in
                guard abs(w - available) > Self.settle else { return }
                UITestTrace.geometry("fit.available", "\(w) was \(available) natural \(natural)")
                Self.still { available = w }
            }
            .clipped()
    }
}

struct DexListRow: View {
    @Environment(DexStore.self) private var dex
    let sticker: Sticker
    let onOpen: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            Button(action: onOpen) {
                HStack(spacing: 14) {
                    DexThumb(sticker: sticker, inset: 2, cornerRadius: 14)
                        .frame(width: 60, height: 60)
                        .shadow(color: .black.opacity(sticker.dexShowsCutout ? 0.16 : 0.08), radius: 3, y: 2)
                        .allowsHitTesting(false)
                        .detailZoomSource(sticker.id)
                    VStack(alignment: .leading, spacing: 4) {
                        DexFitWidth {
                            ZhuyinWordView(headword: sticker.word?.headword ?? "", zhuyin: sticker.word?.readingZhuyin, size: 22, weight: .bold, pinyin: sticker.word?.pinyin)
                        }
                        Text(sticker.word?.meaningJa ?? "").scaledFont(size: 14).foregroundStyle(Theme.muted)
                            .lineLimit(1).minimumScaleFactor(0.8)
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(PressableStyle(scale: 0.98))
            PronounceCircle(text: sticker.word?.headword ?? "", size: 46, prefetch: false)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
    }
}

/// DexDayMap.tsx: one day at a time — round photo pins, a timeline panel, and a day bar (calendar / ‹ ›).
/// Scrolling the timeline walks the map through the day like the web: the word on the reading line is the
/// current word, its stop's pin rises wearing it and the map follows — no tap needed (owner 2026-10-11:
/// 「マップの図鑑、WEB版のようにタイムラインをスクロールしたら、下の単語に移動して。１日のタイムラインをスクロールしたら、
/// その日撮った写真すべてが地図上での反応があるようにして。わざわざ単語をタップしなくても。」).
struct DexMapView: View {
    @Environment(DexStore.self) private var dex
    /// For iPhone Duo's fold (nil in previews that have no router).
    @Environment(AppRouter.self) private var router: AppRouter?
    @Environment(\.appReduceMotion) private var reduceMotion
    let stickers: [Sticker]
    /// How much of the map's top the dex header covers.
    var topCover: CGFloat = 0
    let onOpen: (Sticker) -> Void

    @State private var day: Date?
    @State private var selectedId: String?
    /// The map's frame and the top of the panel / day bar / tab bar stacked over its bottom, in the window: the pins
    /// are framed in the part of the map left uncovered (owner 2026-10-20: the word read in the timeline sat under the
    /// panel). Written only when they move by more than a point or two (no layout ever waits on them).
    @State private var mapFrame: CGRect = .zero
    @State private var coverTop: CGFloat = 0
    @State private var panelOpen: Bool = true
    @State private var position: MapCameraPosition = .automatic
    @State private var showDatePicker: Bool = false
    @State private var visibleRegion: MKCoordinateRegion?
    /// A list move asked for by code — a pin tap (that stop's rows) or a new day (the top). Taken once.
    @State private var listJump: String?
    /// Until then the reading line ignores the rows passing it: the list is being moved by code, not by the
    /// user (web `programmatic`), so the list and the map never fight the user's own scroll.
    @State private var quietUntil: Date = .distantPast

    /// The panel pulled up to its old height (a drag up on its grabber); down again on a drag down.
    @State private var panelExpanded: Bool = false

    /// The timeline panel's heights: low by default, about half of what it was (owner 2026-10-15: the day's list hid
    /// the map while scrolling — one row's picture and time still show, the map stays readable), and the old height
    /// when pulled up.
    static let compactPanelHeight: CGFloat = 128
    static let expandedPanelHeight: CGFloat = 250
    private var panelHeight: CGFloat {
        if wide { return max(Self.expandedPanelHeight, mapFrame.height - topCover - wideReserved) }
        return panelExpanded ? Self.expandedPanelHeight : Self.compactPanelHeight
    }

    /// iPhone Duo's inner screen held sideways: the day and its timeline in a column on the left, the whole rest of
    /// the screen the map (owner 2026-10-30: 「地図の日付とタイムラインが横に無駄に長すぎる…右か左に日付とタイムラインを
    /// 表示し、その反対のページ全体をマップにして」).
    private var wide: Bool { mapFrame.width >= 800 && mapFrame.width > mapFrame.height }
    static let wideColumnWidth: CGFloat = 360
    /// The column fills the left page, up to the fold less a margin (owner 2026-10-30: 「スマホの折り目で画面を半分にして」).
    private var columnWidth: CGFloat {
        guard let fold = router?.foldX, fold > mapFrame.minX + 300 else { return Self.wideColumnWidth }
        return fold - mapFrame.minX - 32
    }
    /// Under the column's timeline: the day bar, the tab bar and the gaps.
    private var wideReserved: CGFloat { (router?.barRoom(84) ?? 84) + 64 + 30 }
    /// The reading line, from the list's top: the row on it is the current word (web `onListScroll`: 35%).
    private var readingLine: CGFloat { panelHeight * 0.35 }
    /// Room under the last row, so the last words too can be scrolled up to the reading line (web
    /// `dex-daymap__timeline-tail`).
    private var timelineTail: CGFloat { panelHeight * 0.4 }
    private static let timelineSpace = "dex.map.timeline"
    private static let timelineTop = "dex.map.timeline.top"

    private var days: [Date] {
        let cal = Calendar.current
        return Array(Set(stickers.map { cal.startOfDay(for: $0.takenAt) })).sorted(by: >)
    }

    private var dayItems: [Sticker] {
        guard let day else { return [] }
        return stickers.filter { Calendar.current.isDate($0.takenAt, inSameDayAs: day) }.sorted { $0.takenAt < $1.takenAt }
    }

    /// day-map.ts groupStops: within 80 m and 40 min of the previous catch = the same stop.
    /// A catch without a location joins the previous stop when it is close in time.
    private var groups: [MapVisit] {
        var out: [MapVisit] = []
        for s in dayItems {
            if var last = out.last, let prev = last.items.last,
               s.takenAt.timeIntervalSince(prev.takenAt) <= 40 * 60, MapVisit.isNear(last, s) {
                last.items.append(s)
                out[out.count - 1] = last
            } else {
                out.append(MapVisit(items: [s]))
            }
        }
        return out
    }

    var body: some View {
        let visits = groups
        let located = visits.filter { $0.coordinate != nil }
        ZStack(alignment: wide ? .bottomLeading : .bottom) {
            Map(position: $position) {
                ForEach(located) { v in
                    Annotation("", coordinate: v.coordinate ?? CLLocationCoordinate2D()) {
                        pin(v)
                    }
                }
            }
            // Owner 2026-09-24: keep the map's own colours and shop/station marks — no grey styling.
            .mapStyle(.standard(elevation: .flat, pointsOfInterest: .all))
            .onMapCameraChange(frequency: .onEnd) { ctx in
                visibleRegion = ctx.region
            }
            .ignoresSafeArea(edges: .bottom)
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { f in
                if abs(f.height - mapFrame.height) > 2 || abs(f.minY - mapFrame.minY) > 2 { mapFrame = f }
            }

            VStack(spacing: 10) {
                if located.isEmpty && !dayItems.isEmpty {
                    Text(L("この日は場所の記録がありません"))
                        .scaledFont(size: 14, weight: .medium).foregroundStyle(Theme.foreground)
                        .padding(.horizontal, 16).frame(minHeight: 40)
                        .background(.regularMaterial, in: Capsule())
                }
                if panelOpen && !dayItems.isEmpty { timeline(visits).transition(.move(edge: .bottom).combined(with: .opacity)) }
                dayBar
            }
            .frame(width: wide ? columnWidth : nil)
            .padding(.horizontal, 16)
            // The first tour's bar stays above the timeline and the day bar (owner 2026-11-24: the map covered).
            .tourAnchor(.dexFoot, if: router?.tour == .dexMap && !wide)
            .onGeometryChange(for: CGFloat.self) { $0.frame(in: .global).minY } action: { y in
                if abs(y - coverTop) > 2 { coverTop = y }
            }
            .padding(.bottom, router?.barRoom(84) ?? 84)
        }
        .onChange(of: coverTop) { old, new in
            // The panel opened, closed or changed height: the word being read stays in sight.
            guard abs(new - old) > 20, let s = dayItems.first(where: { $0.id == selectedId }) else { return }
            focusOn(s)
        }
        .onAppear {
            // The rows laid out under the reading line as the map opens are not the user's scroll: no tick then — the
            // tap that opened the map has already ponned (owner 2026-10-20: two sounds at once on the map icon).
            quietUntil = Date().addingTimeInterval(0.8)
            SoundService.shared.warmTicks()
            if day == nil { day = days.first }
            #if DEBUG
            if let d = StoreShot.mapDay, days.contains(d) { day = d }
            #endif
            focus()
        }
        .onChange(of: day) { _, _ in
            selectedId = dayItems.first?.id
            // A new day starts at its first word, the list at its top (it kept the last day's place).
            jumpList(to: Self.timelineTop)
            focus()
        }
        // A search or filter can leave the shown day with no words: move to the newest day that has some.
        .onChange(of: days) { _, list in
            if let d = day, list.contains(d) { return }
            day = list.first
        }
        .sheet(isPresented: $showDatePicker) {
            NavigationStack {
                ScrollView {
                    DexCalendarView(stickers: stickers, selectedDay: $day, onOpen: onOpen) { picked in
                        day = picked
                        panelOpen = true
                        showDatePicker = false
                    }
                    .padding(.horizontal, 16)
                }
                .toolbar {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button { showDatePicker = false } label: { Image(systemName: "xmark") }
                            .accessibilityLabel(L("閉じる"))
                    }
                }
            }
            .presentationDetents([.medium, .large])
            .presentationContentInteraction(.scrolls)
        }
    }

    /// The share of the map's height covered at the top (the dex header) and at the bottom (the timeline panel, the day
    /// bar and the tab bar). Before the first layout: about what they are on an iPhone.
    private var covered: (top: Double, bottom: Double) {
        guard mapFrame.height > 100, coverTop > 0 else { return (0.22, 0.45) }
        let h = Double(mapFrame.height)
        if wide { return (min(0.45, Double(max(0, topCover)) / h), min(0.3, 92 / h)) }
        let top = Double(max(0, topCover)) / h
        let bottom = Double(max(0, mapFrame.maxY - coverTop + 8)) / h
        return (min(0.45, top), min(0.6, bottom))
    }

    /// The share of the map's width the side column covers (sideways only).
    private var coverLeft: Double {
        guard wide, mapFrame.width > 0 else { return 0 }
        return min(0.55, Double(columnWidth + 32) / Double(mapFrame.width))
    }

    /// DexDayMap frame(): fit the stops within 3 km of the anchor — all of the day's when they are that close, else
    /// the anchor's part of the day only (a Taipei-morning / Tamsui-evening day stays a close-up map; farther stops are
    /// reached through the timeline) — into the part of the map the header and the panel leave uncovered.
    private func focus(anchor: Sticker? = nil) {
        let located = dayItems.compactMap { s -> CLLocationCoordinate2D? in
            guard let la = s.lat, let lo = s.lng else { return nil }
            return CLLocationCoordinate2D(latitude: la, longitude: lo)
        }
        let a: CLLocationCoordinate2D? = anchor.flatMap { s in
            guard let la = s.lat, let lo = s.lng else { return nil }
            return CLLocationCoordinate2D(latitude: la, longitude: lo)
        } ?? located.first
        guard let a else { return }
        let origin = CLLocation(latitude: a.latitude, longitude: a.longitude)
        let pts = located.filter { origin.distance(from: CLLocation(latitude: $0.latitude, longitude: $0.longitude)) <= 3000 }
        guard !pts.isEmpty else { return }
        let lats = pts.map(\.latitude), lngs = pts.map(\.longitude)
        let (minLat, maxLat) = (lats.min() ?? a.latitude, lats.max() ?? a.latitude)
        let (minLng, maxLng) = (lngs.min() ?? a.longitude, lngs.max() ?? a.longitude)
        let cover = covered
        let band = max(0.25, 1 - cover.top - cover.bottom)
        // The pins' own extent with room for the pin drawings (a risen pin is ~90 pt tall), at least a few streets.
        let latSpan = max(0.004, (maxLat - minLat) * 1.5) / band
        // Sideways, the column covers the map's left: the pins sit in the middle of the part on its right.
        let left = coverLeft
        let lngSpan = max(0.004, (maxLng - minLng) * 1.4) / max(0.4, 1 - left)
        // The middle of the uncovered band sits `shift` of the map's height below the map's middle (above it when the
        // bottom is covered more; screen y grows down, latitude up), so the map's centre is that much further north of
        // the pins' middle: a negative shift puts the centre south of them and the pins above the panel.
        let shift = (cover.top - cover.bottom) / 2
        let center = CLLocationCoordinate2D(latitude: (minLat + maxLat) / 2 + shift * latSpan,
                                            longitude: (minLng + maxLng) / 2 - left / 2 * lngSpan)
        withAnimation(.easeInOut(duration: 0.6)) {
            position = .region(MKCoordinateRegion(center: center, span: MKCoordinateSpan(latitudeDelta: latSpan, longitudeDelta: lngSpan)))
        }
    }

    /// Already in sight (inside the part of the map the header and the panel leave uncovered) → don't move; otherwise
    /// frame the day around it.
    private func focusOn(_ s: Sticker) {
        guard let la = s.lat, let lo = s.lng else { return }
        if let r = visibleRegion {
            let cover = covered
            let northEdge = r.center.latitude + r.span.latitudeDelta / 2
            // A pin stands on its point and rises above it: keep its point a little under the header's edge.
            let top = northEdge - r.span.latitudeDelta * (cover.top + 0.08)
            let bottom = northEdge - r.span.latitudeDelta * (1 - cover.bottom - 0.02)
            let west = r.center.longitude - r.span.longitudeDelta / 2
            let lw = west + r.span.longitudeDelta * (coverLeft + 0.08), le = west + r.span.longitudeDelta * 0.92
            if la <= top, la >= bottom, lo >= lw, lo <= le { return }
        }
        focus(anchor: s)
    }

    /// The row on the reading line, brought there by the user's own scroll: it becomes the current word — its
    /// stop's pin rises wearing it, and the map moves there when it is out of view (web `onListScroll`).
    private func read(_ s: Sticker) {
        guard Date() >= quietUntil, s.id != selectedId else { return }
        // A word passing the reading line ticks (owner 2026-10-15; which tick, or none: 設定 › 開発者), with the same
        // light tap as a picker's detent.
        SoundService.shared.tick(.timeline)
        Haptics.selection()
        withAnimation(reduceMotion ? nil : .spring(response: 0.4, dampingFraction: 0.8)) { selectedId = s.id }
        focusOn(s)
    }

    /// Asks the timeline to bring a stop's rows (or its top) up. The rows that move past the reading line on
    /// the way are ignored for a moment, so the move never picks a word of its own.
    private func jumpList(to id: String) {
        quietUntil = Date().addingTimeInterval(0.8)
        listJump = id
    }

    /// Carries out a list move (in a just-opened panel, once it has laid out).
    private func scrollList(to id: String, _ proxy: ScrollViewProxy) {
        listJump = nil
        Task {
            await Task.yield()
            withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.35)) { proxy.scrollTo(id, anchor: .top) }
        }
    }

    /// A stop's round photo pin (web `StopPin`). The stop of the word being read rises and grows with a spring
    /// (web `.dex-pin[data-active]`: translateY(-10px) scale(1.45)), wears that word's photo and shows that
    /// word's own time; the day's other pins stay as they are. The pin keeps one layout size in either state
    /// (the annotation stands on its bottom edge), so only the drawing moves and the map never re-places it.
    private func pin(_ v: MapVisit) -> some View {
        let current = v.items.first { $0.id == selectedId }
        let isOn = current != nil
        let s = current ?? v.items[0]
        let lift: CGFloat = isOn ? 1.36 : 1
        let rise: CGFloat = isOn ? -10 : 0
        let shadowOpacity: Double = isOn ? 0.35 : 0.25
        let shadowRadius: CGFloat = isOn ? 8 : 5
        let shadowY: CGFloat = isOn ? 6 : 2
        return Button {
            let wasOpen = panelOpen
            withAnimation(.spring(response: 0.35, dampingFraction: 0.75)) { selectedId = s.id; panelOpen = true }
            // A pin tap is the one selection the list follows: it brings that stop's rows up to the reading line.
            if !isOn || !wasOpen { jumpList(to: v.id) }
            focusOn(s)
            // The photo on the map opens its word (owner 2026-10-22: 「地図上の写真をタップしても単語の詳細に飛ばない」 —
            // a pin only chose its stop). The stop stays chosen, so the map is where it was on the way back.
            onOpen(s)
        } label: {
            Theme.secondary.frame(width: 48, height: 48)
                .overlay { DexThumb(sticker: s, inset: 5).allowsHitTesting(false) }
                .clipShape(Circle())
                .overlay(Circle().stroke(isOn ? Theme.primary : .white, lineWidth: 3))
                // No count of the stop's words on the pin any more (owner 2026-10-20: 「数字消して」); the timeline lists them.
                .shadow(color: .black.opacity(shadowOpacity), radius: shadowRadius, y: shadowY)
                .scaleEffect(lift, anchor: .bottom)
                .offset(y: rise)
                .overlay(alignment: .bottom) {
                    if isOn {
                        // The current word's own time (not the stop's), just under the risen face.
                        Text(JPDate.time(s.takenAt))
                            .scaledFont(size: 13, weight: .bold, monospacedDigit: true).foregroundStyle(.white)
                            .padding(.horizontal, 10).padding(.vertical, 4)
                            .background(Theme.primary, in: Capsule())
                            .fixedSize()
                            .alignmentGuide(.bottom) { d in d[.top] }
                            .offset(y: -7)
                    }
                }
                .frame(width: 64, height: 76, alignment: .bottom)
        }
        .buttonStyle(.plain)
        .zIndex(isOn ? 1 : 0)
        .animation(reduceMotion ? nil : .spring(response: 0.42, dampingFraction: 0.58), value: isOn)
        .accessibilityLabel(s.word?.headword ?? "")
    }

    private func timeline(_ visits: [MapVisit]) -> some View {
        let line = readingLine
        let space = Self.timelineSpace
        let words = visits.reduce(0) { $0 + $1.items.count }
        return ScrollViewReader { proxy in
            VStack(spacing: 0) {
                panelGrabber
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        Color.clear.frame(height: 0).id(Self.timelineTop)
                        VStack(alignment: .leading, spacing: 0) {
                            ForEach(visits) { v in
                                visitRows(v, line: line, space: space)
                                    .id(v.id)
                            }
                        }
                        .padding(.horizontal, 18)
                        .padding(.bottom, 18)
                        .padding(.top, 6)
                        // From two words up, every word can be scrolled onto the reading line — the last ones too.
                        if words >= 2 {
                            Color.clear.frame(height: timelineTail)
                        }
                    }
                }
                .coordinateSpace(NamedCoordinateSpace.named(space))
                .scrollBounceBehavior(.basedOnSize)
                .frame(maxHeight: panelHeight)
            }
            .background(Theme.card.opacity(0.94), in: .rect(cornerRadius: 26, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 26, style: .continuous).stroke(Theme.border, lineWidth: 1))
            .shadow(color: .black.opacity(0.12), radius: 14, y: 6)
            .animation(reduceMotion ? nil : .spring(response: 0.35, dampingFraction: 0.85), value: panelExpanded)
            // Only a pin tap or a new day moves the list (`jumpList`): a word picked by scrolling or by tapping
            // its row never scrolls it under the user's finger.
            .onAppear {
                if let id = listJump { scrollList(to: id, proxy) }
            }
            .onChange(of: listJump) { _, id in
                if let id { scrollList(to: id, proxy) }
            }
        }
    }

    /// The grabber on the panel's top edge: drag up to pull the list to its old height, down to lower it again (and
    /// down once more to close it); a tap does the same as a drag up or down.
    private var panelGrabber: some View {
        Capsule()
            .fill(Theme.muted.opacity(0.35))
            .frame(width: 40, height: 5)
            .frame(maxWidth: .infinity, minHeight: 22)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 12)
                    .onEnded { g in
                        if g.translation.height < -24 {
                            setPanel(expanded: true)
                        } else if g.translation.height > 24 {
                            if panelExpanded { setPanel(expanded: false) } else { closePanel() }
                        }
                    }
            )
            .onTapGesture { setPanel(expanded: !panelExpanded) }
            .accessibilityElement()
            .accessibilityLabel(panelExpanded ? L("一覧を低くする") : L("一覧を広げる"))
            .accessibilityAddTraits(.isButton)
            .accessibilityIdentifier("dex.map.grabber")
    }

    private func setPanel(expanded: Bool) {
        guard expanded != panelExpanded else { return }
        Haptics.selection()
        // The reading line moves with the panel's height: rows crossing it during the resize are not the user's
        // scroll, so nothing is read (no new word, no map move, no tick) until the spring has settled.
        quietUntil = Date().addingTimeInterval(Self.resizeQuiet)
        panelExpanded = expanded
    }

    /// How long reads stay off after the panel changes height (the spring's 0.35 s response, settled).
    static let resizeQuiet: TimeInterval = 0.7

    private func closePanel() {
        Haptics.selection()
        withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) { panelOpen = false }
    }

    /// One stop: its place, then each word with its own time. Each row watches the reading line; the row that
    /// reaches it is read (`read`) — no tap needed.
    private func visitRows(_ v: MapVisit, line: CGFloat, space: String) -> some View {
        let groupOn = v.items.contains { $0.id == selectedId }
        return HStack(alignment: .top, spacing: 14) {
            VStack(spacing: 0) {
                Circle().fill(groupOn ? Theme.primary : Theme.muted.opacity(0.5)).frame(width: groupOn ? 14 : 11, height: groupOn ? 14 : 11).padding(.top, 5)
                Rectangle().fill(Theme.border).frame(width: 2)
            }
            .frame(width: 16)
            VStack(alignment: .leading, spacing: 10) {
                // The stop keeps its place only; the time range is gone — each word shows its own time (owner
                // 2026-10-11: 「同じ場所で撮ったものは今みたいに同じ幅としてまとめていいけど、それぞれの単語に細かい時間を
                // 割り当てて。時間の幅ではなく。」).
                if v.coordinate != nil || v.placeName != nil {
                    Label {
                        LocalizedPlaceText(lat: v.coordinate?.latitude, lng: v.coordinate?.longitude, saved: v.placeName,
                                           custom: v.ownPlace != nil)
                    } icon: {
                        Image(systemName: "mappin")
                    }
                    .scaledFont(size: 14, weight: .semibold)
                    .foregroundStyle(groupOn ? Theme.primaryInk : Theme.foreground)
                    .lineLimit(1)
                }
                ForEach(v.items) { s in
                    row(s)
                        .onGeometryChange(for: Bool.self) { geo in
                            let f = geo.frame(in: NamedCoordinateSpace.named(space))
                            return f.minY <= line && f.maxY >= line
                        } action: { onLine in
                            if onLine { read(s) }
                        }
                }
            }
            .padding(.bottom, 16)
        }
    }

    private func row(_ s: Sticker) -> some View {
        let isOn = s.id == selectedId
        return Button {
            if isOn { onOpen(s) } else {
                Haptics.selection()
                withAnimation(.spring(response: 0.35, dampingFraction: 0.8)) { selectedId = s.id }
                focusOn(s)
            }
        } label: {
            HStack(spacing: 14) {
                DexThumb(sticker: s, inset: 2, cornerRadius: 14)
                    .frame(width: 64, height: 64)
                    .allowsHitTesting(false)
                VStack(alignment: .leading, spacing: 2) {
                    // The word's own time, to the minute.
                    Text(JPDate.time(s.takenAt))
                        .scaledFont(size: 13, weight: .semibold, monospacedDigit: true)
                        .foregroundStyle(isOn ? Theme.primaryInk : Theme.muted)
                    Text(s.word?.headword ?? "").scaledFont(size: 17, weight: .medium).foregroundStyle(Theme.foreground)
                        .lineLimit(1).minimumScaleFactor(0.45)
                        .taiwanGlyphs(for: s.word?.headword ?? "")
                    if let cap = s.caption, !cap.isEmpty {
                        Text(cap).scaledFont(size: 15).foregroundStyle(Theme.muted).lineLimit(1)
                    } else {
                        Text(s.word?.meaningJa ?? "").scaledFont(size: 15).foregroundStyle(Theme.muted).lineLimit(1)
                    }
                }
                Spacer(minLength: 0)
            }
            // The same padding on or off: a row never changes size as it passes the reading line (it used to
            // grow when picked, which would push the rows under it across the line while scrolling).
            .padding(6)
            .background(isOn ? Theme.primary.opacity(0.1) : .clear, in: .rect(cornerRadius: 20, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).stroke(isOn ? Theme.primary.opacity(0.35) : .clear, lineWidth: 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(PressableStyle(scale: 0.98))
    }

    private var dayBar: some View {
        let idx = day.flatMap { d in days.firstIndex(of: d) }
        return HStack(spacing: 10) {
            Button {
                withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) { panelOpen.toggle() }
                // Opened again: back at the word being read (a new list would start at the top and read its first).
                if panelOpen, let v = groups.first(where: { $0.items.contains { $0.id == selectedId } }) {
                    jumpList(to: v.id)
                }
            } label: {
                Image(systemName: "chevron.down")
                    .font(.system(size: 17, weight: .bold)).foregroundStyle(Theme.background)  // not white: the disc is light in dark mode
                    .rotationEffect(.degrees(panelOpen ? 0 : 180))
                    .frame(width: 48, height: 48)
                    .background(Theme.foreground, in: Circle())
            }
            .buttonStyle(PressableStyle(scale: 0.9))
            .accessibilityLabel(panelOpen ? L("一覧を閉じる") : L("一覧を開く"))
            Text(day.map { JPDate.monthDayWeek($0) } ?? "—")
                .scaledFont(size: 19, weight: .bold).foregroundStyle(Theme.foreground)
            Spacer()
            circleButton("calendar") { showDatePicker = true }.accessibilityLabel(L("日付を選ぶ"))
            circleButton("chevron.left") {
                if let idx, idx + 1 < days.count { day = days[idx + 1] }
            }
            .disabled(idx == nil || (idx ?? 0) + 1 >= days.count)
            .accessibilityLabel(L("前の日"))
            circleButton("chevron.right") {
                if let idx, idx > 0 { day = days[idx - 1] }
            }
            .disabled(idx == nil || idx == 0)
            .accessibilityLabel(L("次の日"))
        }
        .padding(6)
        .background(Theme.card.opacity(0.95), in: Capsule())
        .overlay(Capsule().stroke(Theme.border, lineWidth: 1))
        .shadow(color: .black.opacity(0.12), radius: 12, y: 4)
    }

    private func circleButton(_ icon: String, action: @escaping () -> Void) -> some View {
        Button {
            Haptics.selection()
            action()
        } label: {
            Image(systemName: icon)
                .font(.system(size: 17, weight: .semibold)).foregroundStyle(Theme.foreground)
                .frame(width: 46, height: 46)
                .background(Theme.secondary, in: Circle())
        }
        .buttonStyle(PressableStyle(scale: 0.9))
    }
}

/// One stop on the day map: catches taken close together in time and place. It has no time of its own: the
/// timeline and the pin show each word's time (owner 2026-10-11).
struct MapVisit: Identifiable {
    var items: [Sticker]
    var id: String { items.first?.id ?? "visit-empty" }

    var coordinate: CLLocationCoordinate2D? {
        let pts = items.compactMap { s -> (Double, Double)? in
            guard let la = s.lat, let lo = s.lng else { return nil }
            return (la, lo)
        }
        guard !pts.isEmpty else { return nil }
        let n = Double(pts.count)
        return CLLocationCoordinate2D(latitude: pts.map(\.0).reduce(0, +) / n, longitude: pts.map(\.1).reduce(0, +) / n)
    }

    var placeName: String? { ownPlace ?? items.compactMap(\.locationName).first { !$0.isEmpty } }
    /// A name the learner wrote or picked for one of these photos (`Sticker.locationCustom`): the stop goes by it.
    var ownPlace: String? {
        items.first { $0.locationCustom == true && !($0.locationName ?? "").isEmpty }?.locationName
    }

    static func isNear(_ visit: MapVisit, _ b: Sticker) -> Bool {
        guard let c = visit.coordinate, let lb = b.lat, let lob = b.lng else { return true }
        let d = CLLocation(latitude: c.latitude, longitude: c.longitude).distance(from: CLLocation(latitude: lb, longitude: lob))
        return d <= 80
    }
}

struct EmptyDexView: View {
    let isFiltered: Bool
    let onCamera: () -> Void
    /// Filtered to nothing: one tap back to every word.
    var onClearFilters: (() -> Void)? = nil

    var body: some View {
        VStack(spacing: 14) {
            Image(systemName: isFiltered ? "line.3.horizontal.decrease.circle" : "camera.viewfinder")
                .font(.system(size: 44, weight: .light))
                .foregroundStyle(Theme.primary)
            Text(isFiltered ? L("この条件の単語はまだありません") : L("今日のページはまだ白紙です。"))
                .scaledFont(size: 20)
                .foregroundStyle(Theme.foreground)
            if !isFiltered {
                PrimaryButton(title: L("最初の1枚を撮る"), icon: "camera.fill", sheen: true, action: onCamera)
                    .frame(maxWidth: 260)
            } else if let onClearFilters {
                Button(L("条件を外す"), action: onClearFilters)
                    .scaledFont(size: 15, weight: .semibold)
                    .foregroundStyle(Theme.primaryInk)
                    .frame(minHeight: 44)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 60)
    }
}

/// Film v6's micro shake at the impact: 8 px·e^(−t/.055) (≈ 2.9 pt), 27 Hz across and 23 Hz up and down, over .35 s.
private struct DexImpactShake: ViewModifier, Animatable {
    var t: CGFloat
    /// Where this shake's `t` started (the shake runs while `t − base` goes 0 → 1).
    let base: CGFloat

    var animatableData: CGFloat {
        get { t }
        set { t = newValue }
    }

    func body(content: Content) -> some View {
        let p = t - base
        let u = Double(p) * 0.35
        let a = p > 0 && p < 1 ? 2.9 * exp(-u / 0.055) : 0
        content.offset(x: a * sin(u * 2 * .pi * 27), y: a * 0.6 * cos(u * 2 * .pi * 23))
    }
}

private extension DexSection {
    /// The same squares showing the same things: the card drawn from one is the card drawn from the other.
    func sameSquares(as other: DexSection) -> Bool {
        guard category.no == other.category.no, caughtCount == other.caughtCount, slots.count == other.slots.count else {
            return false
        }
        for (a, b) in zip(slots, other.slots) {
            guard a.id == b.id, a.no == b.no else { return false }
            switch (a.kind, b.kind) {
            case (.caught(let x), .caught(let y)): if x != y { return false }
            case (.shadow(let x), .shadow(let y)): if x != y { return false }
            case (.pending, .pending): break
            default: return false
            }
        }
        return true
    }
}

/// The dex gallery's cards and the word count as last built (`DexView.gallery`, the header's 「n枚」). A reference held
/// in the view's state: filled while the page is drawn, without drawing it again.
final class DexGalleryMemo {
    struct Key: Equatable {
        let version: Int
        let count: Int
        let lang: String
        let uid: String?
        /// The display language (the cards' names and the squares' labels are written in it).
        let reader: String
        let hold: DexBook.Hold?
        let category: Int?
        let day: Date?
        let query: String
    }

    private var key: Key?
    private var built: [DexSection] = []
    /// The cards for a key about to come, built ahead (`prepare`): a catch's landing builds the 図鑑 as it will be after
    /// the hit while the sticker still waits on its stage, so the hit itself only swaps them in.
    private var prepared: (key: Key, sections: [DexSection])?
    private var wordsKey: (version: Int, count: Int, lang: String)?
    private var words = 0
    private var lagKey: (version: Int, count: Int, lang: String, without: String)?
    private var lag = 0
    private var lastStamp = 0

    /// The cards as last built.
    var current: [DexSection] { built }
    /// Category no → a number that is new each time that card's squares change (`DexGallery.stamps`): building the
    /// cards again — a word held back, its room made, the hit, the save coming back — leaves every other card's number
    /// as it was, and those cards are not drawn again.
    private(set) var stamps: [Int: Int] = [:]
    /// Square id → the category card it is in.
    private(set) var places: [String: Int] = [:]

    func sections(for key: Key, build: () -> [DexSection]) -> [DexSection] {
        if key == self.key { return built }
        let fresh: [DexSection]
        if let ready = prepared, ready.key == key {
            fresh = ready.sections
        } else {
            fresh = build()
        }
        prepared = nil
        // Another learner, learning language or display language: nothing drawn before stands.
        let same = self.key.map { $0.lang == key.lang && $0.uid == key.uid && $0.reader == key.reader } ?? false
        var before: [Int: DexSection] = [:]
        if same { for s in built { before[s.category.no] = s } }
        var stamps: [Int: Int] = [:]
        var places: [String: Int] = [:]
        for s in fresh {
            let no = s.category.no
            if let was = before[no], let stamp = self.stamps[no], was.sameSquares(as: s) {
                stamps[no] = stamp
            } else {
                lastStamp += 1
                stamps[no] = lastStamp
            }
            for slot in s.slots { places[slot.id] = no }
        }
        built = fresh
        self.stamps = stamps
        self.places = places
        self.key = key
        return built
    }

    /// Builds the cards for `key` now, to be used when the page asks for that key (`sections(for:build:)`).
    func prepare(_ key: Key, build: () -> [DexSection]) {
        guard key != self.key, prepared?.key != key else { return }
        prepared = (key, build())
    }

    /// How many words the dex has more than without the sticker `id` (1 for a new word on its way in, 0 for another
    /// photo of a word): counted again only after the words change.
    func wordLag(_ stickers: [Sticker], version: Int, lang: String, without id: String) -> Int {
        if let k = lagKey, k.version == version, k.count == stickers.count, k.lang == lang, k.without == id { return lag }
        let all = wordCount(stickers, version: version, lang: lang)
        lag = max(0, all - DexBook.words(stickers.filter { $0.id != id }, lang: lang).count)
        lagKey = (version, stickers.count, lang, id)
        return lag
    }

    /// One per word (`DexBook.words`), counted again only after the words change.
    func wordCount(_ stickers: [Sticker], version: Int, lang: String) -> Int {
        if let k = wordsKey, k.version == version, k.count == stickers.count, k.lang == lang { return words }
        words = DexBook.words(stickers, lang: lang).count
        wordsKey = (version, stickers.count, lang)
        return words
    }
}
