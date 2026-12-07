import SwiftUI
import PhotosUI
import CoreLocation

/// Word detail (WordCard.tsx): a hero card, then one white card per section that has content.
struct WordDetailView: View {
    @Environment(DexStore.self) private var dex
    /// Today's review round (optional: previews have none); told when this page changes the sticker's headword.
    @Environment(ReviewStore.self) private var review: ReviewStore?
    @Environment(\.dismiss) private var dismiss
    private func close() { if let onClose { onClose() } else { dismiss() } }
    /// How long a deleted card stays in the gallery after its page starts to close: longer than the sheet's zoom back
    /// into the tile (about 0.5 s), so the tile is still there when the zoom lands.
    static let closeSettleMs = 700
    @Environment(\.openURL) private var openURL
    @Environment(AppRouter.self) private var router
    @Environment(PlanStore.self) private var plan
    let sticker: Sticker
    /// Set when the page is drawn inside the tab screen, not presented (iPhone Duo with the tabs in the side strip,
    /// `MainTabView.inlineWordPage`): closing it clears the router instead of dismissing a presentation.
    var onClose: (() -> Void)? = nil
    /// DEBUG preview: open scrolled to this section so the simulator frame shows it.
    var previewFocus: CardSection? = nil
    /// DEBUG preview: the selfie side opens on the selfie as it was taken (its 「元の写真」).
    var previewSelfieOriginal: Bool = false
    /// DEBUG preview: the settings panel (「表示する項目と順番」) opens by itself.
    var previewPanel: Bool = false

    @State private var isAddingSelfie: Bool = false
    @AppStorage("reading.pref") private var readingPref: String = "zhuyin"
    /// The page's own settings (docs/word-detail-design.md §9, `SectionsPanel`): 復習モード and what it blurs, and the
    /// page's text size.
    @AppStorage("detail.review") private var reviewOn: Bool = false
    @AppStorage("detail.reviewHide") private var reviewHideRaw: String = ReviewHide.translation.rawValue
    @AppStorage("detail.textScale") private var textScale: Double = 1
    /// The first-swap hint was seen (once for the app, not per word — §3).
    @AppStorage("coach.chunkSwap") private var swapCoachSeen: Bool = false
    /// The parts the learner tapped open while 復習モード blurs them.
    @State private var revealed: Set<String> = []
    /// The example a chunk's number just took the page to (its box glows for a moment), and where to scroll.
    @State private var flashExample: Int?
    @State private var scrollTarget: String?
    /// Every section built (the page's column is a plain stack, 2026-11-30): when the page opens only the first two are
    /// built — what is on screen — and the rest a moment later, once the page has come up (`pageAppeared`), so the page
    /// opens as quickly as it did in a lazy stack. A jump to a section builds them all first.
    @State private var allSections = false
    @State private var autoplayed: String = ""
    @State private var prefs: CardPrefsStore = .shared
    @State private var showSections: Bool = false
    @State private var editingHead: Bool = false
    @State private var headDraft: String = ""
    @State private var isSavingHead: Bool = false
    @State private var toast: String?
    @State private var confirmDelete: Bool = false
    @State private var showSelfie: Bool = false
    @State private var flipAngle: Double = 0
    /// The front shows the cut-out wherever the word has one (owner 2026-10-09 / 2026-10-11); a choice made in the
    /// long-press picker (元の写真) swaps it for this visit.
    @State private var showCutout: Bool = true
    /// The cut-out's width ÷ height once it is drawn: the hero takes the cut-out's own shape (no empty box above
    /// and below it, owner 2026-10-11: 「単語の詳細のページの上の余白なくして」).
    @State private var cutoutRatio: CGFloat?
    /// The original photo, full screen: the photo side's 「元の写真」 button, or a tap on a picture without a selfie.
    @State private var showingOriginal: Bool = false
    /// The selfie side shows the selfie as it was taken instead of its cut-out (its 「元の写真」 button).
    @State private var selfieOriginal: Bool = false
    /// The selfie's and its cut-out's width ÷ height once drawn (the selfie is shown whole, at its own shape).
    @State private var selfieRatio: CGFloat?
    @State private var selfieCutRatio: CGFloat?
    @State private var pickingHero: Bool = false
    @State private var refreshing: Set<CardSection> = []
    @State private var editingCaption: Bool = false
    @State private var captionDraft: String = ""
    /// Sections being filled by the server right now (web AutoFillSections).
    @State private var filling: Set<CardSection> = []
    @State private var reporting: Bool = false
    @State private var reportNote: String = ""
    /// The item picked under 「違う項目を選ぶ」: asks what is wrong with it before sending (nil = none).
    @State private var reportItem: String?
    @State private var isFixing: Bool = false
    /// A report or 「作り直す」 without the AI consent: the consent sheet instead (nothing is sent).
    @State private var askAIConsent: Bool = false
    @State private var isReplacing: Bool = false
    /// Photos of this word from later encounters (the server's list, used when the dex has none of its re-encounters),
    /// paged in the hero by swiping and by the slideshow (page 0 = the main picture).
    @State private var laterPhotos: [StickerPhoto] = []
    @State private var heroPage: Int = 0
    /// Later pictures' cut-outs' width ÷ height once drawn, by id.
    @State private var laterRatios: [String: CGFloat] = [:]
    /// A finger is on the hero (pressing) or swiping it (the slideshow waits; a swipe the scroll view takes over
    /// resets by itself), the hero is on screen, and which way the last slide went.
    @State private var pressing: Bool = false
    @State private var swiping: Bool = false
    /// The one-time hint beside the turn button (「タップで自撮りへ」): shown for a moment on the first word with a selfie
    /// after the app is installed (owner 2026-11-01), then never again.
    @AppStorage("coach.selfieFlip") private var selfieCoachSeen: Bool = false
    @State private var showSelfieHint: Bool = false
    @State private var heroVisible: Bool = true
    @State private var slideForward: Bool = true
    /// How far a finger has pulled the photo sideways (the next or the previous photo comes in beside it), and the
    /// photo's width.
    @State private var dragX: CGFloat = 0
    @State private var heroWidth: CGFloat = 0
    /// A finger is bringing the next photo in (no slide of its own when it becomes the page's), and it is finishing.
    @State private var handSwap: Bool = false
    @State private var handTurning: Bool = false
    /// Every time the word was taken, and where, opened under the photo on screen's.
    @State private var placesOpen: Bool = false
    /// The photo whose place is being put right (`PlaceEditSheet`).
    @State private var editingPlace: Sticker?
    /// What decides the picture's height (`heroHeight`): the scrolling page's size, the date card and the word's
    /// card under the picture.
    @State private var viewportSize: CGSize = .zero
    @State private var viewportMinX: CGFloat = 0
    @State private var metaHeight: CGFloat = 0
    @State private var headHeight: CGFloat = 0
    /// `derived`'s last answer.
    @State private var memo = DerivedMemo()
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.appReduceMotion) private var reduceMotion
    @Environment(\.horizontalSizeClass) private var widthClass
    @Environment(\.pageWidthOverride) private var pageWidthOverride

    /// The word as the dex has it now. A page opened on a catch still being saved (owner 2026-10-11: 「キャッチしたての
    /// ときその単語の詳細に進めない」 — it now opens at once) becomes the saved word in place when the save is done.
    private var current: Sticker { dex.current(sticker.id) ?? sticker }
    /// Still being saved: no id on the server yet, so nothing here asks the server about it and the edits wait
    /// (「保存しています…」 in the top bar). A word without its word id yet waits the same way for its notes.
    private var isProvisional: Bool { DexStore.isProvisional(current.id) }
    /// The bundled sample word: shown like any other, but nothing about it is edited, reported or asked of the server.
    private var isSample: Bool { current.isSample }
    private var isLocked: Bool { isProvisional || isSample }
    /// Its save failed and it waits to be saved again (「保存待ち」): kept in the dex, never removed (owner 2026-10-15).
    private var isUnsaved: Bool { dex.isUnsaved(current.id) }
    private var word: Word? { current.word }
    private var extras: WordExtras? { word?.extras }
    private var headword: String { word?.headword ?? "" }

    /// The word's later photos (`encounter-<id>`), oldest first: each paged in the hero with the first photo's tools
    /// (owner 2026-10-30: 「2回目3回目だと…無いから足して」).
    private var laterCaptures: [Sticker] { dex.laterCaptures(of: current) }
    /// The photo on screen: the first (page 0) or a later one. The hero's pictures, its tools and its sheet follow it.
    private var shown: Sticker {
        guard heroPage > 0, let s = laterCaptures[safe: heroPage - 1] else { return current }
        return s
    }
    /// The photo on screen can be changed: the first once saved, a later one once its record is on the server.
    private var shownEditable: Bool { shown.id == current.id ? !isLocked : dex.savedEncounterId(shown) != nil }

    /// A selfie can be taken for this photo (its own photo, a front camera, already saved).
    private var canTakeSelfie: Bool { shown.hasOwnPhoto && SelfieCamera.isAvailable && shownEditable }

    /// 自撮りを撮る in the long-press photo sheet, under 写真を替える (owner 2026-10-14); nil = not offered.
    private var selfieHandler: ((UIImage) async -> Void)? {
        guard canTakeSelfie else { return nil }
        return { image in await addSelfie(image) }
    }

    /// The question for an item picked under 「違う項目を選ぶ」, and whether it is open.
    private var reportItemTitle: String { L("「\(Self.itemTitle(reportItem))」のどこが違いましたか？") }
    private var reportItemShown: Binding<Bool> {
        Binding(get: { reportItem != nil }, set: { shown in if !shown { reportItem = nil } })
    }

    /// The learner's own pictures; a word caught without one shows its internet stand-in instead.
    private var photos: [String] {
        let own = [current.cutoutImageUrl, current.objectImageUrl].compactMap { $0 }
        return own.isEmpty ? [current.placeholderImageUrl].compactMap { $0 } : own
    }

    /// The page itself: the top bar, the jump chips and the scrolling cards (kept apart from `body`'s alerts and tasks
    /// so the compiler can check each in reasonable time).
    private var page: some View {
        VStack(spacing: 0) {
            topBar
            ScrollViewReader { proxy in
            VStack(spacing: 0) {
            // The chips that take the page to a section (§0), under the top bar, staying while the page scrolls.
            if !jumpSections.isEmpty { jumpBar(proxy) }
            Group {
                if wideWord {
                    // iPhone Duo held sideways: the picture, the place, the word and its meaning large on the left page,
                    // the other sections on the right (owner 2026-10-30: 「左側に切り抜きの写真と撮った場所、日本語訳は左の
                    // 画面を使って大きく表示して、右側にそれ以外の例文などのほかの項目を並べて」).
                    // The left page ends on the fold (owner 2026-10-30: 「スマホの折り目で画面を半分にして」).
                    let leftWidth = (router.foldX.map { min(viewportSize.width - 320, max(320, $0 - viewportMinX)) }
                        ?? viewportSize.width * 0.5).rounded()
                    HStack(alignment: .top, spacing: 0) {
                        ScrollView { pageColumn(width: leftWidth) { leadCards(withFirstSection: true) } }
                            .frame(width: leftWidth)
                        ScrollView { pageColumn(width: viewportSize.width - leftWidth) { restCards(skipFirstSection: true) } }
                    }
                } else {
                    ScrollView {
                        pageColumn(width: nil) {
                            leadCards(withFirstSection: false)
                            restCards(skipFirstSection: false)
                        }
                    }
                }
            }
            // Up and down only: never a sideways bounce.
            .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { f in
                UITestTrace.geometry("word.viewport", "\(f)")
                viewportSize = f.size
                viewportMinX = f.minX
            }
            .background(
                LinearGradient(colors: [Theme.background, Theme.backgroundDeep], startPoint: .top, endPoint: .bottom)
                    .ignoresSafeArea()
            )
            .onAppear {
                if let f = previewFocus {
                    Task { try? await Task.sleep(for: .milliseconds(400)); proxy.scrollTo(f.id, anchor: .top) }
                }
            }
            .onChange(of: scrollTarget) { _, target in
                guard let target else { return }
                scrollTarget = nil
                buildAllSections()
                // The examples' card is brought on screen first, then the example itself (kept from when the cards were
                // built lazily: it also reads well as two short moves).
                guard target.hasPrefix("example-") else {
                    withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.35)) { proxy.scrollTo(target, anchor: .center) }
                    return
                }
                withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.3)) { proxy.scrollTo(CardSection.example.id, anchor: .top) }
                Task {
                    try? await Task.sleep(for: .milliseconds(320))
                    withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.25)) { proxy.scrollTo(target, anchor: .center) }
                }
            }
            // The first tour's section: brought up under the jump chips, where its light lands.
            .onChange(of: router.tourSection) { _, section in
                guard router.tour == .wordSection, let section else { return }
                buildAllSections()
                withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.45)) { proxy.scrollTo(section.id, anchor: .top) }
            }
            .onAppear { syncTourSections() }
            .onChange(of: jumpSections) { _, _ in syncTourSections() }
            .onChange(of: router.tour) { _, _ in syncTourSections() }
            }
            }
        }
        .onChange(of: reviewOn) { _, _ in revealed = [] }
        .onChange(of: reviewHideRaw) { _, _ in revealed = [] }
        .onChange(of: current.id) { _, _ in revealed = [] }
    }

    /// The page is two pages side by side: iPhone Duo's inner screen held sideways.
    private var wideWord: Bool { viewportSize.width >= 800 && viewportSize.width > viewportSize.height }

    /// A column of the page's cards: its margins, its width (exactly the screen's on the iPhone, `PageColumnWidth`), and
    /// the page's text size and review mode.
    private func pageColumn<Content: View>(width: CGFloat?, @ViewBuilder _ content: () -> Content) -> some View {
        // Not lazy (2026-11-30). A `LazyVStack` here (2026-10-31, when every chunk row was still measured up to nine
        // times) kept a word page that learns Mandarin busy for minutes after a scroll brought its last cards (台湾メモ)
        // in: sizing the scroll view, the lazy stack kept switching its cards between built and put away
        // (`LazyLayoutViewCache.updateItemPhase` under `ScrollViewLayoutComputer.sizeThatFits`, the main thread never
        // free — UI tests ja/zh and en/zh, 11-03, 11-04 and again from 11-30, on every branch). A chunk row now works out
        // its size once (`ChunkLineView.fit`), so the plain stack builds the whole page; its opening time is measured by
        // `ios-word-open.yml`.
        VStack(spacing: 14) { content() }
            .padding(.horizontal, 16)
            .padding(.top, 8)
            .padding(.bottom, 40)
            // Exactly the screen's width, even when a part comes out a few points wider (an example line drawn a
            // hair wider than measured, a long translation): wider content let the page slide sideways while it
            // scrolled and spring back (owner 2026-10-28: 「スクロールすると横揺れする」, up to 37 px on a device).
            .modifier(PageColumnWidth(width: width ?? pageWidthOverride, fill: width != nil))
            // 「文字の大きさ」 and 復習モード of the page's settings (§9) reach every part of the page.
            .environment(\.pageTextScale, CGFloat(textScale))
            .environment(\.reviewMask, reviewMask)
    }

    /// The picture, the date and place, the word; side by side also the first section (its meaning).
    @ViewBuilder
    private func leadCards(withFirstSection: Bool) -> some View {
        if isUnsaved { unsavedBanner }
        if !photos.isEmpty { photoHero }
        metaCard
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { h in
                UITestTrace.geometry("word.meta", "\(h) was \(metaHeight)"); metaHeight = h
            }
        heroCard
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { h in
                UITestTrace.geometry("word.head", "\(h) was \(headHeight)"); headHeight = h
            }
        if withFirstSection, let first = firstShownSection {
            sectionList([first])
        }
    }

    /// The encounters, the sections (without the first when it is on the left page) and the footer.
    @ViewBuilder
    private func restCards(skipFirstSection: Bool) -> some View {
        // The list of every photo and place is in metaCard now; this is the server's list when no re-encounter rows
        // could be read.
        if !isLocked, laterCaptures.isEmpty { EncounterHistoryView(stickerId: current.id) }
        // Web WordCard: no frequency/register meters and no separate "使う場面" card
        // (owner: メーターいらない). Register is a chip word in the header only.
        // The textbook word's own sections (ニュアンス・似た語との違い・由来) are never written for a photo word: no skeleton
        // for them while its explanation is written (UI test 2026-11-30, en/zh: three never-ending skeletons at the foot of
        // a photo word's page, and the page kept laying itself out after a scroll).
        let book = current.isBookOnly
        let shown = visibleSections.filter { hasContent($0) || (isFilling($0) && (book || !$0.isBookDeep)) }
        let listed = skipFirstSection ? shown.filter { $0 != firstShownSection } : shown
        sectionList(allSections ? listed : Array(listed.prefix(2)))
        if allSections { footer }
    }

    /// Builds the sections not built yet (`allSections`), without animation: they are below the screen.
    private func buildAllSections() {
        guard !allSections else { return }
        var t = Transaction()
        t.disablesAnimations = true
        withTransaction(t) { allSections = true }
    }

    private func sectionList(_ sections: [CardSection]) -> some View {
        ForEach(sections) { section in
            if hasContent(section) {
                sectionView(section)
                    // The first tour goes through the sections one by one (owner 2026-10-28).
                    .tourAnchor(.wordSection, if: router.tour == .wordSection && router.tourSection == section)
                    .transition(.asymmetric(insertion: .opacity.combined(with: .move(edge: .bottom)), removal: .opacity))
                    // The UI tests' trace (11-30, en/zh word page busy after a scroll): sections made and dropped.
                    .onAppear { UITestTrace.geometry("section.appear", section.rawValue) }
                    .onDisappear { UITestTrace.geometry("section.disappear", section.rawValue) }
            } else {
                SectionSkeleton(title: section.title, icon: section.icon)
                    .transition(.opacity)
                    .onAppear { UITestTrace.geometry("skeleton.appear", section.rawValue) }
            }
        }
    }

    /// The first tour's walk through this page: the sections it shows, in order; the first is lit once there is one (a
    /// word caught a moment ago may still be getting them written).
    private func syncTourSections() {
        guard router.tour.isWord else { return }
        router.tourSections = jumpSections
        if router.tour == .wordSection, router.tourSection == nil, let first = jumpSections.first {
            Task {
                try? await Task.sleep(for: .milliseconds(450))
                guard router.tour == .wordSection, router.tourSection == nil else { return }
                withAnimation(.spring(response: 0.4, dampingFraction: 0.88)) { router.tourSection = first }
            }
        }
    }

    /// The jump chips under the top bar (§0).
    private func jumpBar(_ proxy: ScrollViewProxy) -> some View {
        SectionJumpBar(sections: jumpSections, target: learningLang) { s in
            let built = allSections
            buildAllSections()
            // A section built just now is placed in the next frame: the move waits for it.
            DispatchQueue.main.asyncAfter(deadline: .now() + (built ? 0 : 0.05)) {
                withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.35)) { proxy.scrollTo(s.id, anchor: .top) }
            }
        }
        .padding(.vertical, 2)
        .background(Theme.background)
        .overlay(alignment: .bottom) { Rectangle().fill(Theme.border).frame(height: 1) }
        .tourAnchor(.wordJump)
    }

    /// Once the page is on screen: the hero's picture, and the previews' starting state.
    private func pageAppeared() {
        UITestTrace.log("word page appeared")
        // The rest of the sections once the page has come up (its opening zoom is about 0.4 s). Straight away when the
        // page will be scrolled at once: a preview's focus, the first tour's walk through the sections.
        if previewFocus != nil || router.tour.isWord {
            buildAllSections()
        } else {
            Task {
                try? await Task.sleep(for: .milliseconds(450))
                buildAllSections()
            }
        }
        applyHeroRole(animated: false)
        if previewSelfieOriginal { selfieOriginal = true }
        if previewPanel {
            Task {
                try? await Task.sleep(for: .milliseconds(700))
                showSections = true
            }
        }
    }

    var body: some View {
        let _ = UITestTrace.tick("WordDetailView")
        page
        .alert(L("ひと言"), isPresented: $editingCaption) {
            TextField(L("その場のメモ"), text: $captionDraft)
            Button(L("キャンセル"), role: .cancel) {}
            Button(L("保存")) {
                let text = captionDraft
                Task {
                    do { try await dex.updateCaption(current, caption: text); Haptics.success() }
                    catch { Haptics.warning(); showToast(L("保存できませんでした。もう一度お試しください。")) }
                }
            }
        }
        // Keyed on the word id and the sticker id: a catch saved while its page is open runs these once it is saved.
        .task(id: current.wordId + "|" + L10n.lang) { await autoFill() }
        .task(id: current.id) { if !isLocked { await dex.autoHero(current) } }
        // The developer's 「作り直す」 gate (`AdminAccess.isAdmin`) is asked here too, not only on 設定: asked once
        // per account, so a word page opened before 設定 ever was still offers it to an admin.
        .task { await AdminAccess.shared.refresh() }
        // An example shown without its scene label is still shown; why it has none goes to the developer log.
        .task(id: current.id + "|" + L10n.lang + "|labels") {
            for line in ExampleItem.missingLabels(sentence: word?.exampleSentence, extras: extras, target: learningLang) {
                DevLog.shared.add("example", "\(headword) \(line)")
            }
        }
        // Every picture is cut out (owner 2026-10-11): a photo without a cut-out yet gets one now, behind the page
        // (the scissors button is gone). Never for a catch still being saved (`needsCutout`).
        .task(id: current.id + "|cutout") {
            if CutoutBackfill.needsCutout(current) { await CutoutBackfill.shared.make(for: current, dex: dex) }
        }
        // A later photo without its cut-out gets one too, when it is shown (owner 2026-10-30).
        .task(id: shown.id + "|" + (shown.objectImageUrl ?? "") + "|cutout") {
            guard shown.id != current.id, CutoutBackfill.needsCutout(shown) else { return }
            await CutoutBackfill.shared.make(for: shown, dex: dex)
        }
        .task(id: sticker.id + "|play") {
            // The word is read once when its page opens (web WordCard autoplay, 400 ms) — keyed on the page's own
            // sticker, so a catch saved while its page is open is not read a second time.
            guard autoplayed != sticker.id else { return }
            autoplayed = sticker.id
            try? await Task.sleep(for: .milliseconds(400))
            if !Task.isCancelled { SoundService.shared.speak(headword) }
        }
        .onAppear { prefs.use(learningLang) }
        .onChange(of: learningLang) { _, l in prefs.use(l) }
        .onAppear { pageAppeared() }
        .aiConsentSheet(isPresented: $askAIConsent)
        .sheet(item: $editingPlace) { s in placeSheet(s) }
        .sheet(isPresented: $pickingHero) {
            HeroPhotoPickerSheet(sticker: shown, onPick: { role in
                if let eid = dex.savedEncounterId(shown) {
                    try await dex.setEncounterHeroRole(eid, role: role)
                } else {
                    try await dex.setHeroRole(current, role: role)
                }
                applyHeroRole(animated: true)
            }, onReplace: { item in
                // 写真を替える sits at the bottom of this sheet now (owner 2026-10-11).
                Task { await replacePhoto(item) }
            }, onSelfie: selfieHandler)
            .presentationDetents([.medium, .large])
            .presentationDragIndicator(.visible)
            .presentationCornerRadius(32)
        }
        // A picked item: what is wrong with it goes with the report (it went empty, so the fix was made blind —
        // 尺 photographed as a ruler but explained as a measure word, owner 2026-10-14).
        .alert(reportItemTitle, isPresented: reportItemShown) {
            TextField(L("例: 写真の物ではなく別の意味になっている（書かなくても大丈夫）"), text: $reportNote)
            Button(L("キャンセル"), role: .cancel) { reportItem = nil }
            Button(L("直してもらう")) {
                let item = reportItem ?? "auto"
                reportItem = nil
                reportAndFix(item: item)
            }
        } message: {
            Text(L("書いた内容をAIに伝えて、その項目だけを直します。"))
        }
        .alert(L("どこが違いましたか？"), isPresented: $reporting) {
            TextField(L("例: 読み方が違う（書かなくても大丈夫）"), text: $reportNote)
            Button(L("キャンセル"), role: .cancel) {}
            Button(L("直してもらう")) { reportAndFix() }
        } message: {
            Text(L("AIが間違っている項目を見つけ、辞書と照らして、その項目だけを直します。"))
        }
        .alert(L("単語を直す"), isPresented: $editingHead) {
            TextField(learningLang == "en" ? L("英語で入力") : learningLang == "ja" ? L("日本語で入力") : L("繁体字で入力"), text: $headDraft)
            Button(L("キャンセル"), role: .cancel) {}
            Button(L("直す")) { saveHeadword() }
        } message: {
            Text(L("この写真が指す単語だけを変えます。中身は新しく作ります。"))
        }
        .overlay(alignment: .bottom) {
            if let toast {
                Text(toast)
                    .scaledFont(size: 14, weight: .semibold)
                    .foregroundStyle(.white)
                    .padding(.horizontal, 18)
                    .padding(.vertical, 12)
                    .background(Theme.toastInk.opacity(0.92), in: Capsule())
                    .padding(.bottom, 30)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .confirmationDialog(L("この単語を図鑑から削除しますか？"), isPresented: $confirmDelete, titleVisibility: .visible) {
            Button(L("削除"), role: .destructive) {
                // A 「保存待ち」 word was never written to the server: it is thrown away here, and the catch is not counted.
                // The page closes first and the card leaves the gallery only after the page has gone: the page zooms
                // back into the card's tile on close, and a tile already removed crashed the app (Sentry 2026-11-26,
                // `UIPreviewTarget requires that the container view is in a window`, deleting 筆袋).
                let gone = current
                let dex = dex
                if let pid = dex.unsaved[gone.id] {
                    close()
                    plan.undoCatch()
                    Task {
                        try? await Task.sleep(for: .milliseconds(Self.closeSettleMs))
                        dex.discardUnsaved(pendingId: pid)
                        dex.refreshPending()
                    }
                    return
                }
                Task {
                    do {
                        try await dex.deleteFromServer(gone)
                        close()
                        try? await Task.sleep(for: .milliseconds(Self.closeSettleMs))
                        dex.forgetDeleted(gone)
                    } catch {
                        Haptics.warning()
                        let reason = (error as? LocalizedError)?.errorDescription ?? ""
                        showToast(reason.isEmpty ? L("削除できませんでした。通信を確かめてください。") : reason)
                    }
                }
            }
            Button(L("キャンセル"), role: .cancel) {}
        }
    }

    // MARK: - Top bar & hero

    private var topBar: some View {
        HStack {
            Text(headword)
                .scaledFont(size: 15, weight: .medium)
                .foregroundStyle(Theme.muted)
                .taiwanGlyphs(for: headword)
            if isProvisional {
                HStack(spacing: 5) {
                    if isUnsaved && !dex.isRetrying(current.id) {
                        Image(systemName: "icloud.and.arrow.up")
                        Text(L("保存待ち"))
                    } else {
                        ProgressView().controlSize(.mini)
                        Text(L("保存しています…"))
                    }
                }
                .scaledFont(size: 12, weight: .semibold)
                .foregroundStyle(isUnsaved ? Theme.primaryInk : Theme.muted)
                .accessibilityElement(children: .combine)
            }
            // 「復習中 {1} / {2}」: how many of the blurred parts have been looked at (§9).
            if reviewOn, !reviewKeys.isEmpty {
                Text(L("復習中 \(reviewKeys.filter { revealed.contains($0) }.count) / \(reviewKeys.count)"))
                    .scaledFont(size: 12, weight: .bold, monospacedDigit: true)
                    .foregroundStyle(Theme.primaryInk)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .background(Theme.primary.opacity(0.1), in: Capsule())
                    .accessibilityIdentifier("detail.reviewCount")
            }
            Spacer()
            Button {
                Haptics.selection()
                showSections = true
            } label: {
                Image(systemName: "slider.horizontal.3")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(Theme.foreground)
                    .frame(width: 44, height: 44)
                    .background(Theme.card, in: Circle())
                    .overlay(Circle().stroke(Theme.border, lineWidth: 1))
            }
            .buttonStyle(PressableStyle(scale: 0.9))
            .accessibilityLabel(L("表示する項目と順番"))
            .accessibilityIdentifier("detail.sections")
            .tourAnchor(.wordSections)
            .popover(isPresented: $showSections, arrowEdge: .top) {
                SectionsPanel(prefs: prefs, sampleWord: headword, sampleMeaning: word?.meaningJa ?? "")
                    .accessibilityIdentifier("detail.sections.panel")
                    .presentationCompactAdaptation(.popover)
                    .presentationBackground(Theme.background.mix(with: Theme.primary, by: 0.06))
            }
            Button { close() } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(Theme.foreground)
                    .frame(width: 44, height: 44)
                    .background(Theme.card, in: Circle())
                    .overlay(Circle().stroke(Theme.border, lineWidth: 1))
            }
            .buttonStyle(PressableStyle(scale: 0.9))
            .accessibilityLabel(L("閉じる"))
            .accessibilityIdentifier("detail.close")
        }
        .padding(.horizontal, 16)
        .padding(.top, 12)
        .padding(.bottom, 6)
        .background(Theme.background)
        .overlay(alignment: .bottom) { Rectangle().fill(Theme.border).frame(height: 1) }
    }

    /// The headword, its reading, part of speech and register. Tighter than before (owner 2026-10-11: 「単語の見出しの
    /// 項目の余白を減らして」); the error report moved to the bottom of the page, beside 削除 (as on the web).
    private var heroCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            // The speaker on the middle of the characters, even with pinyin over them (§1).
            HStack(alignment: .hanCenter, spacing: 10) {
                ZhuyinWordView(headword: headword, zhuyin: word?.readingZhuyin, size: 38 * CGFloat(textScale), weight: .heavy,
                               pinyin: word?.pinyin, language: learningLang)
                    .opacity(isSavingHead ? 0.4 : 1)
                Button {
                    headDraft = headword
                    editingHead = true
                } label: {
                    Group {
                        if isSavingHead { ProgressView() } else { Image(systemName: "pencil") }
                    }
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Theme.muted)
                    .frame(width: 44, height: 44)
                }
                .disabled(isSavingHead || isLocked)
                .accessibilityLabel(L("単語を直す"))
                Spacer(minLength: 8)
                // 発音チェック (2026-11-28). Its sheet lives inside the button, not on this page.
                PronunciationCoachButton(headword: headword, zhuyin: word?.readingZhuyin, pinyin: word?.pinyin,
                                         language: learningLang)
                DetailSpeakButton(text: headword, style: .hero)
            }
            // The part of speech in everyday names and 書き言葉 / 話し言葉 (owner 2026-12-01: 「すべての単語の詳細に単語の品詞を
            // 書いて。品詞の区分は一般的な…」「教科書の品詞の区別は使わないで」「書き言葉か話し言葉か知りたい。どちらでもない場合は
            // 書かなくていい」 — 10-20's 「品詞の欄消していいわ…すべて名詞だから」 changed now that textbook words come in).
            WordTagsRow(partOfSpeech: word?.partOfSpeech, register: extras?.wordRegister)
            // The reading line only when the zhuyin ruby cannot be drawn (web hides it otherwise). With ピンイン chosen
            // the headword already carries it over each character.
            if readingPref != "pinyin", (word?.readingZhuyin ?? "").isEmpty, let p = word?.pinyin, !p.isEmpty {
                Text(p).scaledFont(size: 14).foregroundStyle(Theme.muted)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        // 版25 (owner 2026-10-25: 「見出しの単語の背景白なのに…背景色ついてる。白にして」): a white card like the others.
        .background(Theme.card, in: .rect(cornerRadius: 24, style: .continuous))
        .accessibilityIdentifier("detail.head")
        .overlay(RoundedRectangle(cornerRadius: 24, style: .continuous).stroke(Theme.border, lineWidth: 1))
        .shadow(color: .black.opacity(0.04), radius: 8, y: 2)
    }

    /// web ReportButton: let the AI find what is wrong, or point at the item yourself. At the bottom of the page,
    /// beside 削除 (owner 2026-10-11, as on the web 2026-10-02).
    private var reportMenu: some View {
        Menu {
            Button(L("AIに探してもらう"), systemImage: "sparkle.magnifyingglass") {
                guard AIConsent.shared.isGranted else { askAIConsent = true; return }
                reportNote = ""
                reporting = true
            }
            Section(L("違う項目を選ぶ")) {
                ForEach(reportItems, id: \.self) { item in
                    Button(Self.itemTitle(item)) {
                        guard AIConsent.shared.isGranted else { askAIConsent = true; return }
                        reportNote = ""
                        reportItem = item
                    }
                }
            }
        } label: {
            HStack(spacing: 6) {
                if isFixing { ProgressView().controlSize(.mini) } else { Image(systemName: "flag") }
                Text(isFixing ? L("直しています…") : L("報告"))
            }
            .scaledFont(size: 16, weight: .semibold)
            .foregroundStyle(Theme.foreground.opacity(0.8))
            .padding(.horizontal, 18)
            .frame(minHeight: 48)
            .background(Theme.secondary, in: Capsule())
            .overlay(Capsule().stroke(Theme.border, lineWidth: 1))
        }
        .disabled(isFixing || current.wordId.isEmpty)
        .accessibilityLabel(L("この語の誤りを報告"))
        .accessibilityIdentifier("detail.report")
    }

    /// The learner's visible sections that exist for this word's language.
    private var visibleSections: [CardSection] {
        let all = CardSection.sections(for: learningLang)
        // The textbook word's own sections (ニュアンス・似た語との違い・由来) are only on a word read from a page: a photo
        // word's page lists exactly what it listed before them (UI test 2026-11-30: zh word pages hung after a scroll).
        let book = current.isBookOnly
        return prefs.visible.filter { all.contains($0) && (book || !$0.isBookDeep) }
    }

    /// Being written right now: one section (auto-fill) or the reader's whole explanation.
    private func isFilling(_ s: CardSection) -> Bool {
        filling.contains(s) || (!s.isExternal && dex.generatingWords.contains(current.wordId))
    }

    // MARK: - Photo hero (flips to the selfie like a card; slides through the word's photos)

    private var frontPath: String? {
        showCutout ? (shown.cutoutImageUrl ?? shown.objectImageUrl ?? shown.placeholderImageUrl)
            : (shown.objectImageUrl ?? shown.cutoutImageUrl ?? shown.placeholderImageUrl)
    }
    private var hasSelfie: Bool { shown.selfieImageUrl != nil }

    /// A later encounter's picture in the hero: the re-encounter's cut-out where it saved one, else its photo — shown
    /// like the first one (owner 2026-10-15: the second and later photos were not cut-outs). Read from the dex's
    /// re-encounters (with their cut-outs); a server without them falls back to the photo list (`listStickerPhotos`,
    /// photos only).
    private struct LaterPhoto: Identifiable, Equatable {
        let id: String
        /// The storage path (signed by the dex); nil = only a signed link from the photo list.
        let path: String?
        let link: String?
        let isCutout: Bool
        let takenAt: Date?
        let place: String?
    }

    private var laterFaces: [LaterPhoto] {
        let met = dex.encounterEntries.filter { $0.stickerId == current.id }.sorted { $0.at < $1.at }
        if !met.isEmpty {
            return met.map { e in
                LaterPhoto(id: e.id, path: e.cutout ?? e.image, link: nil, isCutout: e.cutout != nil, takenAt: e.at, place: e.place)
            }
        }
        return laterPhotos.map { p in
            LaterPhoto(id: p.id, path: nil, link: p.url, isCutout: false, takenAt: SupabaseDate.parse(p.takenAt), place: p.place)
        }
    }

    /// Seconds each photo stays before the next slides in (owner 2026-10-15: 1枚目→2枚目→…→最後→1枚目 automatically).
    static let slideInterval: Double = 3

    /// The photo's widest on iPhone Duo's open screen (the regular width class, owner 2026-10-28 「iphone duo用に完全
    /// 対応」): across the whole 669 pt a 4 : 5 photo stood about 800 pt tall, nearly the screen; at 440 pt it takes about
    /// as much of the screen as on an iPhone, in the middle of the page.
    static let wideHeroWidth: CGFloat = 440
    /// The picture is never smaller than this (a short screen, very large text).
    static let minHeroHeight: CGFloat = 150

    /// The picture's box is about half the page (owner 2026-11-01: 「単語の詳細の半分ぐらいを占める大きさに…その大きさで
    /// 固定して」), the same for every word of a device whatever the cut-out's shape, so when and where it was taken and the
    /// word always stand at the same height under it. Where the two cards would not fit under half (a short screen, very
    /// large text), as much as leaves them on screen. Scrolling no longer changes its size (the shrinking of the same day
    /// was dropped: 「その機能はやっぱりいらない」). Until the page is measured, no limit.
    private var heroHeight: CGFloat? {
        let h = viewportSize.height
        guard h > 0 else { return nil }
        var box = h * Self.heroShare
        if metaHeight > 0, headHeight > 0 {
            let unsaved: CGFloat = isUnsaved ? 80 : 0
            box = min(box, h - 8 - 14 - metaHeight - 14 - headHeight - 14 - Self.nextCardPeek - unsaved)
        }
        return max(Self.minHeroHeight, box)
    }

    /// The picture's share of the page's height.
    static let heroShare: CGFloat = 0.5
    /// How much of the card under the word shows at the bottom when the page opens.
    static let nextCardPeek: CGFloat = 24

    /// The first section shown under the word's card (its meaning, normally): on the left page when held sideways.
    private var firstShownSection: CardSection? {
        visibleSections.first { hasContent($0) }
    }

    /// The slideshow waits while a finger is on the photo, while the selfie or an original photo is shown, while the
    /// photo sheet is open, while the photo is off screen and while the app is in the background.
    private var slidePaused: Bool {
        pressing || swiping || showSelfie || selfieOriginal || showingOriginal || pickingHero || !heroVisible || scenePhase != .active
    }

    /// The hero, plus the photos from later encounters: they slide by every few seconds and can be swiped through.
    private var photoHero: some View {
        let later = laterFaces
        return ZStack {
            heroFace(later)
                .id(heroPage)
                .transition(slideTransition)
                .offset(x: dragX)
        }
        .frame(maxWidth: widthClass == .regular && !wideWord ? Self.wideHeroWidth : .infinity)
        .frame(height: heroHeight)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { w in
            UITestTrace.geometry("word.heroWidth", "\(w) was \(heroWidth)"); heroWidth = w
        }
        // The photo coming in beside it, under the finger (owner 2026-10-31: 「スワイプしてスムーズに画像を変更」).
        .overlay {
            let next = dragX < 0 ? heroPage + 1 : heroPage - 1
            if dragX != 0, (0...later.count).contains(next) {
                neighbourFace(next, later)
                    .offset(x: dragX + (dragX < 0 ? 1 : -1) * (heroWidth + Self.pageGap))
                    .allowsHitTesting(false)
            }
        }
        // UIKit recognizers (`HeroGestures.swift`): the sideways pan begins only for a sideways movement, so an
        // up-and-down drag on the picture scrolls the page; the long press fails as soon as the finger moves.
        .gesture(SidewaysPan(
            onBegan: { swiping = true },
            onChanged: { x in pull(x, count: later.count) },
            onEnded: { x, vx in
                swiping = false
                letGo(x, velocity: vx, count: later.count)
            },
            onCancelled: {
                swiping = false
                guard !handTurning else { return }
                if dragX != 0 { withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) { dragX = 0 } }
                handSwap = false
            }))
        // 長押し: この単語をどの絵で見せるか選ぶ（Web HeroPhotoPicker）。 Not while the catch is still being saved.
        // A finger held on the photo also holds the slideshow (`pressing`).
        .gesture(HoldPress(onPressing: { pressing = $0 }, onLongPress: {
            guard shownEditable else { return }
            Haptics.impact(.medium)
            pickingHero = true
        }))
        .overlay(alignment: .bottom) {
            if !later.isEmpty, !showSelfie {
                HStack(spacing: 6) {
                    ForEach(0...later.count, id: \.self) { i in
                        Capsule().fill(.white.opacity(i == heroPage ? 1 : 0.5))
                            .frame(width: i == heroPage ? 18 : 7, height: 7)
                    }
                }
                .padding(.horizontal, 10).padding(.vertical, 6)
                .background(.black.opacity(0.35), in: Capsule())
                .padding(.bottom, 6)
                .animation(.snappy, value: heroPage)
                .accessibilityHidden(true)
            }
        }
        // The one-time hint by the turn button: the first word with a selfie after the install, for a few seconds.
        .task(id: "\(hasSelfie)|\(selfieCoachSeen)") {
            guard hasSelfie, !selfieCoachSeen else { return }
            try? await Task.sleep(for: .milliseconds(600))
            guard !Task.isCancelled else { return }
            withAnimation(.spring(response: 0.4, dampingFraction: 0.8)) { showSelfieHint = true }
            try? await Task.sleep(for: .seconds(4))
            guard !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: 0.3)) { showSelfieHint = false }
            selfieCoachSeen = true
        }
        .onChange(of: showSelfie) { _, _ in
            // Turned once: the learner knows the tap.
            if showSelfieHint { withAnimation(.easeOut(duration: 0.2)) { showSelfieHint = false } }
            selfieCoachSeen = true
        }
        .accessibilityAdjustableAction { dir in
            guard !later.isEmpty else { return }
            switch dir {
            case .increment: heroPage = min(heroPage + 1, later.count)
            case .decrement: heroPage = max(heroPage - 1, 0)
            @unknown default: break
            }
        }
        .onScrollVisibilityChange(threshold: 0.3) { heroVisible = $0 }
        // Each photo opens on its own picture (its cut-out, or its chosen side), at its own shape.
        .onChange(of: heroPage) { _, _ in
            cutoutRatio = nil
            selfieRatio = nil
            selfieCutRatio = nil
            selfieOriginal = false
            showCutout = true
            applyHeroRole(animated: false)
        }
        // Keyed on the page shown too: each photo gets its full time, also after a swipe.
        .task(id: "\(later.count)|\(heroPage)|\(slidePaused)") { await autoSlide(count: later.count) }
        // The selfie's cut-out (its people and what they hold) is made on this phone before the card is turned.
        .task(id: shown.selfieImageUrl ?? "") {
            if let p = shown.selfieImageUrl, shownEditable { SelfieCutouts.shared.request(p, dex: dex) }
        }
        // Keyed on the photo too: a replaced photo reloads the list while the page is open. A catch still being
        // saved has no photos on the server yet (the list is read once it is saved).
        .task(id: "\(current.id)|\(current.objectImageUrl ?? "")") {
            guard !isLocked else { return }
            // Opened from a later photo (the album, the map): that photo first (check 2026-11-03 H7: it opened on
            // the first photo and the later one came only with the slideshow).
            let opening = router.detailEncounterId
            router.detailEncounterId = nil
            let all = await StickerPhoto.load(stickerId: current.id)
            laterPhotos = all.filter { !$0.first }
            heroPage = opening.flatMap { id in laterFaces.firstIndex { $0.id == id }.map { $0 + 1 } } ?? 0
        }
    }

    /// The space between two photos side by side while one is pulled across.
    static let pageGap: CGFloat = 24

    /// A finger pulling the photo sideways by `w` points: it follows the finger, with the next (or the previous) photo
    /// beside it; at either end it gives a little and springs back.
    private func pull(_ w: CGFloat, count: Int) {
        guard count > 0, !showSelfie, !handTurning else { return }
        let hasNext = w < 0 ? heroPage < count : heroPage > 0
        handSwap = true
        dragX = hasNext ? w : w / 3
    }

    /// Let go after pulling `w` points at `velocity` points a second: past a third of the photo (or flicked) the next
    /// photo finishes coming in, else the photo goes back.
    private func letGo(_ w: CGFloat, velocity: CGFloat, count: Int) {
        guard count > 0, !showSelfie, !handTurning, heroWidth > 0 else {
            if dragX != 0 { withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) { dragX = 0 } }
            handSwap = false
            return
        }
        let forward = w < 0
        let target = forward ? heroPage + 1 : heroPage - 1
        // Where the finger would be a moment later at this speed (the flick).
        let predicted = w + velocity * 0.15
        let far = abs(w) > heroWidth / 3 || abs(predicted) > heroWidth * 0.6
        guard far, (0...count).contains(target) else {
            withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) { dragX = 0 } completion: { handSwap = false }
            return
        }
        Haptics.selection()
        handTurning = true
        let end = (forward ? -1 : 1) * (heroWidth + Self.pageGap)
        withAnimation(.spring(response: 0.3, dampingFraction: 0.92)) { dragX = end } completion: {
            // The photo that came in is now the page's own, in the same place: no slide of its own, only the
            // picture's height settling to its shape.
            slideForward = forward
            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.2)) {
                heroPage = target
                dragX = 0
            } completion: {
                handSwap = false
                handTurning = false
            }
        }
    }

    /// A photo as its page opens (its cut-out, else its photo), without the page's buttons: the one beside the photo
    /// while a finger pulls it. Drawn like `mainFace`, so nothing changes when it becomes the page's photo.
    @ViewBuilder
    private func neighbourFace(_ page: Int, _ later: [LaterPhoto]) -> some View {
        if page > 0, laterCaptures[safe: page - 1] == nil, let p = later[safe: page - 1] {
            laterFace(p, number: page + 1)
        } else {
            let s = page == 0 ? current : (laterCaptures[safe: page - 1] ?? current)
            let path = s.cutoutImageUrl ?? s.objectImageUrl ?? s.placeholderImageUrl
            let isCut = path != nil && path == s.cutoutImageUrl
            (isCut ? Color.clear : Theme.surface2)
                .aspectRatio(isCut ? Self.cutRatio(ImageCache.shared.image(for: path ?? "")?.size) : 0.8, contentMode: .fit)
                .overlay {
                    StickerImage(path: path, url: dex.url(for: path, preferThumb: false), contentMode: isCut ? .fit : .fill)
                        .padding(isCut ? 14 : 0)
                        .shadow(color: .black.opacity(isCut ? 0.2 : 0), radius: 10, y: 7)
                }
                .clipShape(.rect(cornerRadius: 28, style: .continuous))
                .shadow(color: .black.opacity(0.14), radius: 16, y: 8)
        }
    }

    /// The next photo slides in from the right (from the left going back); with Reduce Motion they cross-fade. One a
    /// finger brought in is already in place.
    private var slideTransition: AnyTransition {
        if handSwap { return .identity }
        if reduceMotion { return .opacity }
        return .asymmetric(insertion: .move(edge: slideForward ? .trailing : .leading).combined(with: .opacity),
                           removal: .move(edge: slideForward ? .leading : .trailing).combined(with: .opacity))
    }

    private func slide(to page: Int, forward: Bool) {
        slideForward = forward
        withAnimation(reduceMotion ? .easeInOut(duration: 0.4) : .spring(response: 0.55, dampingFraction: 0.9)) { heroPage = page }
    }

    /// After `slideInterval` the next photo, the last one followed by the first again. Only with more than one photo.
    private func autoSlide(count: Int) async {
        guard count > 0, !slidePaused else { return }
        try? await Task.sleep(for: .seconds(Self.slideInterval))
        guard !Task.isCancelled, !slidePaused else { return }
        slide(to: (heroPage + 1) % (count + 1), forward: true)
    }

    @ViewBuilder
    private func heroFace(_ later: [LaterPhoto]) -> some View {
        if heroPage > 0, laterCaptures[safe: heroPage - 1] == nil, let p = later[safe: heroPage - 1] {
            // Only the server's photo list (no re-encounter rows read): the photo alone.
            laterFace(p, number: heroPage + 1)
        } else {
            mainFace
        }
    }

    /// A later encounter's picture, shown like the first one — its cut-out standing on the page, or its photo on the
    /// card — with when and where it was taken.
    private func laterFace(_ p: LaterPhoto, number: Int) -> some View {
        let url = p.path.flatMap { dex.url(for: $0, preferThumb: false) } ?? p.link.flatMap { URL(string: $0) }
        return Group {
            if p.isCutout {
                Color.clear
                    .aspectRatio(min(1.8, max(0.8, laterRatios[p.id] ?? 1)), contentMode: .fit)
                    .overlay {
                        StickerImage(path: p.path, url: url, contentMode: .fit, onLoad: { size in
                            guard size.height > 0 else { return }
                            withAnimation(.easeOut(duration: 0.2)) { laterRatios[p.id] = size.width / size.height }
                        })
                        .padding(14)
                        .shadow(color: .black.opacity(0.2), radius: 10, y: 7)
                        .allowsHitTesting(false)
                    }
            } else {
                Theme.surface2  // photo placeholder (was a fixed light grey, glaring in dark mode)
                    .aspectRatio(0.8, contentMode: .fit)
                    .overlay {
                        if p.path != nil {
                            StickerImage(path: p.path, url: url, contentMode: .fill)
                                .allowsHitTesting(false)
                        } else {
                            AsyncImage(url: url) { phase in
                                if let img = phase.image { img.resizable().scaledToFill() } else { ProgressView() }
                            }
                            .allowsHitTesting(false)
                        }
                    }
                    .clipShape(.rect(cornerRadius: 28, style: .continuous))
                    .shadow(color: .black.opacity(0.14), radius: 16, y: 8)
            }
        }
        .contentShape(.rect(cornerRadius: 28))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(L("\(number)回目に撮った写真"))
    }

    /// The hero's shape: a cut-out's own width ÷ height (kept between a tall 0.8 and a wide 1.8, so neither a bottle
    /// nor a long bench makes the page odd), a photo the 4:5 card.
    private func heroRatio(isCut: Bool, path: String?) -> CGFloat {
        guard isCut else { return 0.8 }
        if let cutoutRatio { return min(1.8, max(0.8, cutoutRatio)) }
        return Self.cutRatio(path.flatMap { ImageCache.shared.image(for: $0) }?.size)
    }

    /// A cut-out's shape from its size (square until it is known).
    private static func cutRatio(_ size: CGSize?) -> CGFloat {
        guard let size, size.height > 0 else { return 1 }
        return min(1.8, max(0.8, size.width / size.height))
    }

    /// The selfie side shows the selfie's cut-out — its people and the thing they hold (`SelfieCutouts`) — once this
    /// phone has made it, with 「元の写真」 at the top to see the selfie as it was taken (owner 2026-10-15:
    /// 「タップしたら自撮りになり、自撮りもデフォルトでは切り抜きを表示し、右上に元の写真ボタンを表示し、元の自撮り画像を
    /// 見えるようにする」).
    private var selfieCutReady: Bool {
        shown.selfieImageUrl.map { SelfieCutouts.shared.state(for: $0) == .ready } ?? false
    }

    @ViewBuilder
    private func faceBody(back: Bool) -> some View {
        if back, let selfie = shown.selfieImageUrl {
            if selfieCutReady && !selfieOriginal {
                Color.clear
                    .aspectRatio(min(1.8, max(0.6, selfieCutRatio ?? 0.8)), contentMode: .fit)
                    .overlay {
                        SelfieCutoutImage(path: selfie) { size in
                            guard size.height > 0 else { return }
                            withAnimation(.easeOut(duration: 0.2)) { selfieCutRatio = size.width / size.height }
                        }
                        .padding(14)
                        .shadow(color: .black.opacity(0.2), radius: 10, y: 7)
                        .allowsHitTesting(false)
                    }
                    .transition(.opacity)
            } else {
                // The selfie as it was taken: the whole picture at its own shape, as wide as the page — never cut to
                // the word's cut-out's shape (it was, and showed small and cropped).
                Theme.surface2
                    .aspectRatio(selfieRatio ?? 0.75, contentMode: .fit)
                    .overlay {
                        StickerImage(path: selfie, url: dex.url(for: selfie, preferThumb: false), contentMode: .fit,
                                     onLoad: { size in
                                         guard size.height > 0 else { return }
                                         withAnimation(.easeOut(duration: 0.2)) { selfieRatio = size.width / size.height }
                                     })
                            .allowsHitTesting(false)
                            .id(selfie)
                    }
                    .transition(.opacity)
            }
        } else {
            let path = frontPath
            let isCut = showCutout && path == shown.cutoutImageUrl
            // A word read from a page shows its picture (Pro) in place of the characters' crop once it has one
            // (`WordPictureViews.swift`; it reads the pictures itself, so this page is not redrawn by them).
            WordPictureHero(headword: pictureJob?.headword) {
                if shown.isBookOnly, shown.objectImageUrl == nil, let w = word, !w.headword.isEmpty {
                    // A word read from a page with no picture yet: the characters themselves, set large — not the
                    // characters cut from the photo (owner 2026-12-06: 「その画像の中の文字を使ってるから見づらい」).
                    WordGlyphCard(headword: w.headword)
                } else {
                // A cut-out stands on the page by itself — no grey box around it (owner 2026-10-11); a photo keeps its card.
                (isCut ? Color.clear : Theme.surface2)
                    .aspectRatio(heroRatio(isCut: isCut, path: shown.cutoutImageUrl), contentMode: .fit)
                    .overlay {
                        StickerImage(path: path, url: dex.url(for: path, preferThumb: false), contentMode: isCut ? .fit : .fill,
                                     onLoad: isCut ? { size in
                                         guard size.height > 0 else { return }
                                         withAnimation(.easeOut(duration: 0.2)) { cutoutRatio = size.width / size.height }
                                     } : nil)
                            .padding(isCut ? 14 : 0)
                            .shadow(color: .black.opacity(isCut ? 0.2 : 0), radius: 10, y: 7)
                            .allowsHitTesting(false)
                            .id(path)
                    }
                }
            }
        }
    }

    /// 単語の絵 (Pro, owner 2026-11-29 案 A): a word read from a page — no photo of its own, only the characters' crop —
    /// gets a picture made, and made again, at the top of its page. nil for every other word (and while it is saved).
    private var pictureJob: WordPictures.Job? {
        guard shown.isBookOnly, shown.objectImageUrl == nil, !isLocked, let w = word, !w.headword.isEmpty else { return nil }
        let meaning = ReaderLanguage.shown(w.meaningJa)
        return WordPictures.Job(headword: w.headword, pinyin: w.pinyin ?? "", meaning: meaning.isEmpty ? w.headword : meaning,
                                sentence: w.exampleSentence)
    }

    private var mainFace: some View {
        let back = showSelfie
        let path = back ? shown.selfieImageUrl : frontPath
        return faceBody(back: back)
            .overlay(alignment: .topTrailing) {
                if back {
                    // The selfie's own 「元の写真」: the selfie as it was taken, in place; again (切り抜き) back to the
                    // cut-out. Only when there is a cut-out to go back to.
                    if selfieCutReady {
                        heroIcon(selfieOriginal ? "person.crop.square" : "arrow.up.left.and.arrow.down.right",
                                 label: selfieOriginal ? L("切り抜き") : L("元の写真"), id: "detail.selfieOriginal") {
                            withAnimation(.easeInOut(duration: 0.25)) { selfieOriginal.toggle() }
                        }
                        .padding(2)
                    }
                } else if hasSelfie, originalPath != nil {
                    // The photo side's original photo, full screen (without a selfie the tap on the picture opens it).
                    heroIcon("arrow.up.left.and.arrow.down.right", label: L("元の写真"), id: "detail.viewOriginal") {
                        showingOriginal = true
                    }
                    .padding(2)
                }
            }
            .overlay(alignment: .bottomTrailing) {
                // With a selfie, a tap anywhere on the picture turns the card (photo ⇄ selfie); the small turn button on
                // the corner says so, and the hint beside it is shown once per install (owner 2026-11-01).
                if hasSelfie {
                    HStack(spacing: 4) {
                        if showSelfieHint {
                            Text(back ? L("タップで戻る") : L("タップで自撮りへ"))
                                .scaledFont(size: 12, weight: .semibold)
                                .foregroundStyle(.white)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 5)
                                .background(.black.opacity(0.55), in: Capsule())
                                .transition(.opacity.combined(with: .move(edge: .trailing)))
                                .allowsHitTesting(false)
                        }
                        heroIcon("arrow.triangle.2.circlepath", label: back ? L("タップで戻る") : L("タップで自撮りへ"),
                                 id: "detail.flipSelfie") { flip() }
                    }
                    .padding(2)
                }
            }
            .overlay(alignment: .bottom) {
                // 「絵を作る」・「絵を作っています…」・作り直す (Pro): only on a word read from a page, never on the selfie side.
                if !back, let job = pictureJob { WordPictureHeroControls(job: job) }
            }
            .overlay(alignment: .bottomLeading) {
                // An internet picture says whose it is (Unsplash asks for the photographer's name).
                if !back, path != nil, path == shown.placeholderImageUrl, let name = shown.placeholderCredit?.name, !name.isEmpty {
                    Label(name, systemImage: "camera")
                        .scaledFont(size: 12, weight: .semibold)
                        .lineLimit(1)
                        .foregroundStyle(.white)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(.black.opacity(0.55), in: Capsule())
                        .padding(12)
                        .allowsHitTesting(false)
                        .accessibilityLabel(L("撮影：\(name)"))
                }
            }
            .clipShape(.rect(cornerRadius: 28, style: .continuous))
            // While the catch is being saved (「保存しています…」), the blue-white light runs round the picture itself
            // (owner 2026-11-24: 「やっぱり危険少ないところも光らせて」). Not while it waits to be saved again (保存待ち).
            .waitBeam(isProvisional && (!isUnsaved || dex.isRetrying(current.id)), cornerRadius: 28)
            // A plain photo: no foil, glare or tilt over it (owner 2026-10-09).
            .scaleEffect(x: back ? -1 : 1)
            .rotation3DEffect(.degrees(flipAngle), axis: (x: 0, y: 1, z: 0), perspective: 0.45)
            .shadow(color: .black.opacity(0.14), radius: 16, y: 8)
            .contentShape(.rect(cornerRadius: 28))
            .onTapGesture {
                // With a selfie: turn the card. Without one: the original photo, full screen.
                if hasSelfie {
                    flip()
                } else if originalPath != nil {
                    Haptics.selection()
                    showingOriginal = true
                }
            }
            .fullScreenCover(isPresented: $showingOriginal) {
                OriginalPhotoViewer(path: originalPath, url: dex.url(for: originalPath, preferThumb: false))
            }
            .accessibilityAction(named: L("表示する写真を選ぶ")) { if shownEditable { pickingHero = true } }
            .accessibilityElement(children: .contain)
            .accessibilityLabel(back ? L("自撮り写真") : L("写真"))
            .accessibilityAction(named: L("元の写真を見る")) {
                if back, selfieCutReady {
                    selfieOriginal = true
                } else if originalPath != nil {
                    showingOriginal = true
                }
            }
    }

    /// A small round button on a corner of the picture (owner 2026-11-01: back on the picture's corners, as icons only,
    /// so they cover next to nothing of the cut-out: 「切り抜きの画像の邪魔にならない配置と大きさにして。ただしユーザーが
    /// 見えるように」). The tap area is 44 pt; the visible circle 30.
    private func heroIcon(_ icon: String, label: String, id: String, action: @escaping () -> Void) -> some View {
        Button {
            Haptics.selection()
            action()
        } label: {
            Image(systemName: icon)
                .font(.system(size: 13, weight: .bold))
                .foregroundStyle(.white)
                .frame(width: 30, height: 30)
                .background(.black.opacity(0.45), in: Circle())
                .frame(width: 44, height: 44)
                .contentShape(Circle())
        }
        .buttonStyle(PressableStyle(scale: 0.9))
        .accessibilityLabel(label)
        .accessibilityIdentifier(id)
    }

    /// The photo as it was taken (not the cut-out); a word with no photo of its own shows its stand-in.
    private var originalPath: String? {
        shown.objectImageUrl ?? shown.placeholderImageUrl ?? shown.cutoutImageUrl
    }

    /// Shows the side the learner chose (`hero_role`): the selfie is the card's back, the cut-out a toggle.
    private func applyHeroRole(animated: Bool) {
        let role = shown.heroRole
        let wantSelfie = role == "selfie" && hasSelfie
        let change = {
            // The picture the learner chose in 「表示する写真」, when the page opens too (owner 2026-10-21: the original
            // photo shows only when chosen there; 2026-11-01: a page opened after choosing 「元の写真」 still showed the
            // cut-out — it used to start on the cut-out whatever was chosen). No choice, or 切り抜き: the cut-out.
            showCutout = !(role == "object" && shown.objectImageUrl != nil)
            if wantSelfie != showSelfie {
                showSelfie = wantSelfie
                flipAngle = wantSelfie ? 180 : 0
            }
        }
        if animated && !reduceMotion {
            withAnimation(.spring(response: 0.5, dampingFraction: 0.78), change)
        } else {
            change()
        }
    }

    /// Half-turn with the image swapped at 90° so the selfie reads as the card's back side. The selfie side always
    /// opens on its cut-out.
    private func flip() {
        guard hasSelfie else { return }
        Haptics.impact(.light)
        if reduceMotion {
            withAnimation(.easeInOut(duration: 0.2)) {
                showSelfie.toggle()
                selfieOriginal = false
            }
            return
        }
        let target: Double = showSelfie ? 0 : 180
        withAnimation(.easeIn(duration: 0.16)) { flipAngle = 90 } completion: {
            showSelfie.toggle()
            selfieOriginal = false
            withAnimation(.spring(response: 0.42, dampingFraction: 0.72)) { flipAngle = target }
        }
    }

    // MARK: - Meta (when and where it was taken; the one-liner only when one was written)

    /// The top of the page is when and where the photo was taken (owner 2026-10-11: 「単語の詳細の一番上は撮った詳しい
    /// 時刻と場所だけ」). The one-liner shows only when one was written at the catch (still editable with its pencil);
    /// the memory curve is no longer on this page (the review screen has it).
    private var metaCard: some View {
        let all = [current] + laterCaptures
        return VStack(alignment: .leading, spacing: 4) {
            if all.count == 1 {
                takenAtLabel(current)
                if mapsURL(for: current) != nil || placeEditable(current) { placeButton(current) }
            } else {
                // Taken more than once: the photo on screen first — 2回目 while the second photo is shown — and every
                // time with its place folded under 「撮った場所（n回）」 (owner 2026-10-31: 「全ての地名を…表示する必要はない。
                // 折りたたんで」; no map, the place names only: 「地図はたさなくていい。地名だけでいい」).
                let at = all.firstIndex { $0.id == shown.id } ?? 0
                captureRow(all[at], number: at + 1)
                Button {
                    Haptics.selection()
                    withAnimation(reduceMotion ? nil : .snappy) { placesOpen.toggle() }
                } label: {
                    HStack(spacing: 6) {
                        Text(L("撮った場所（\(all.count)回）"))
                            .scaledFont(size: 14, weight: .semibold)
                        Image(systemName: "chevron.down")
                            .scaledFont(size: 12, weight: .semibold)
                            .rotationEffect(.degrees(placesOpen ? 180 : 0))
                        Spacer(minLength: 0)
                    }
                    .foregroundStyle(Theme.muted)
                    .frame(minHeight: 36)
                    .contentShape(.rect)
                }
                .buttonStyle(PressableStyle(scale: 0.98))
                .accessibilityIdentifier("detail.places")
                if placesOpen {
                    ForEach(Array(all.enumerated()), id: \.element.id) { i, s in
                        if i != at {
                            Divider().overlay(Theme.border).padding(.vertical, 2)
                            captureRow(s, number: i + 1)
                        }
                    }
                    .transition(.opacity)
                }
            }
            if let cap = current.caption, !cap.isEmpty {
                Divider().overlay(Theme.border).padding(.vertical, 4)
                Button {
                    captionDraft = cap
                    editingCaption = true
                } label: {
                    HStack(alignment: .center) {
                        // The app's own font, not the handwriting (owner 2026-10-15).
                        Text(cap).scaledFont(size: 17).foregroundStyle(Theme.foreground.opacity(0.9))
                            .multilineTextAlignment(.leading)
                        Spacer()
                        Image(systemName: "pencil").font(.system(size: 16)).foregroundStyle(Theme.muted)
                            .frame(width: 44, height: 40, alignment: .trailing)
                    }
                    .contentShape(.rect)
                }
                .buttonStyle(PressableStyle(scale: 0.98))
                .disabled(isLocked)
                .accessibilityLabel(L("ひと言を編集"))
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.card, in: .rect(cornerRadius: 22, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).stroke(Theme.border, lineWidth: 1))
        .shadow(color: .black.opacity(0.05), radius: 8, y: 3)
    }

    /// When it was taken, to the minute.
    private func takenAtLabel(_ s: Sticker) -> some View {
        Label {
            Text(JPDate.full(s.takenAt))
                .scaledFont(size: 15, weight: .medium, monospacedDigit: true)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        } icon: {
            Image(systemName: "clock").scaledFont(size: 14)
        }
        .foregroundStyle(Theme.foreground.opacity(0.8))
        .frame(minHeight: 30, alignment: .leading)
        .accessibilityIdentifier(s.id == current.id ? "detail.takenAt" : "detail.takenAt.later")
    }

    /// 「n回目」, when and where one photo was taken.
    private func captureRow(_ s: Sticker, number: Int) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(L("\(number)回目"))
                .scaledFont(size: 12, weight: .bold, monospacedDigit: true)
                .foregroundStyle(.white)
                .padding(.horizontal, 8).padding(.vertical, 3)
                .background(Theme.primary, in: Capsule())
            VStack(alignment: .leading, spacing: 0) {
                takenAtLabel(s)
                if mapsURL(for: s) != nil || placeEditable(s) { placeButton(s) }
            }
        }
    }

    /// Where it was taken, by name (never 「地図を開く」 in place of the name). A tap offers to put it right (owner
    /// 2026-10-31: 「ユーザーが場所を直す機能もつけて。地図上で指定できるまたは場所の名前を変更できるように」) and to open
    /// Maps there; a photo with no place saved offers to add one.
    private func placeButton(_ s: Sticker) -> some View {
        let known = mapsURL(for: s) != nil
        return Menu {
            if placeEditable(s) {
                Button(known ? L("場所を直す") : L("場所を追加"), systemImage: "pencil") { editingPlace = s }
            }
            if let url = mapsURL(for: s) {
                Button(L("マップで開く"), systemImage: "map") { openURL(url) }
            }
        } label: {
            HStack(spacing: 8) {
                Image(systemName: known ? "mappin.and.ellipse" : "mappin.slash").scaledFont(size: 14)
                if known {
                    LocalizedPlaceText(lat: s.lat, lng: s.lng, saved: s.locationName, fallback: L("撮影地"),
                                       custom: s.locationCustom ?? false)
                        .scaledFont(size: 15, weight: .semibold)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                } else {
                    Text(L("場所を追加")).scaledFont(size: 15, weight: .semibold)
                }
                Spacer(minLength: 4)
                Image(systemName: "pencil").scaledFont(size: 13, weight: .semibold).foregroundStyle(Theme.muted)
            }
            .foregroundStyle(known ? Theme.primaryInk : Theme.muted)
            .frame(minHeight: 36)
            .contentShape(.rect)
        }
        .accessibilityIdentifier(s.id == current.id ? "detail.place" : "detail.place.later")
    }

    /// Its place can be put right: the first photo once saved, a later one once its record is on the server.
    private func placeEditable(_ s: Sticker) -> Bool {
        s.id == current.id ? !isLocked : dex.savedEncounterId(s) != nil
    }

    /// The sheet that puts a photo's place right.
    private func placeSheet(_ s: Sticker) -> some View {
        let at = s.lat.flatMap { lat in s.lng.map { CLLocationCoordinate2D(latitude: lat, longitude: $0) } }
        return PlaceEditSheet(start: at, startName: s.locationName ?? "", startCustom: s.locationCustom ?? false) { point, name, custom in
            try await dex.setCapturePlace(s, lat: point.latitude, lng: point.longitude, name: name, custom: custom)
        }
        .presentationDragIndicator(.visible)
    }

    private func mapsURL(for s: Sticker) -> URL? {
        let q = (s.locationName ?? headword).addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? ""
        if let lat = s.lat, let lng = s.lng { return URL(string: "https://maps.apple.com/?ll=\(lat),\(lng)&q=\(q)") }
        if let name = s.locationName, !name.isEmpty { return URL(string: "https://maps.apple.com/?q=\(q)") }
        return nil
    }

    // MARK: - Sections

    private var meaningCard: some View {
        WordMeaningCard(meaning: word?.meaningJa ?? "")
    }

    // MARK: - Section routing (card-sections.ts: draw only what has content)

    /// The word's language, corrected from its headword when the stored one is wrong (I4: "lamp" saved
    /// as a Mandarin word showed measure words and a Taiwan note).
    private var learningLang: String { derived.learningLang }
    /// Every example the card holds: the main example and every other usage pattern's example (`ExampleItem.all`).
    private var allExamples: [ExampleItem] {
        ExampleItem.all(sentence: word?.exampleSentence, translation: word?.exampleTranslation, extras: extras, target: learningLang)
    }
    /// 「使い方チャンク」 in the server's order (= most natural and frequent first, owner 2026-10-25), as shown: numbered 1, 2, 3…
    private var chunks: [UsageChunk] { derived.chunks }
    /// 「例文」 as shown, with the chunk each one is shown under (its number and colours, §4/§10). Only examples that use a
    /// chunk, one per chunk in the chunks' order (owner 2026-10-26: 「例文はチャンク専用」 — an unnumbered example before 1
    /// was odd). A card none of whose examples uses a chunk (older cards) shows its examples unnumbered.
    private var shownExamples: [(item: ExampleItem, hit: ChunkRules.ExampleHit?)] { derived.shownExamples }

    /// The chunks, examples and language worked out from the word's card — once per card, display language and choice
    /// of sections. The page asks for them dozens of times each time it is drawn, and each time ran the chunk rules over
    /// every chunk and example, so the page came up late after a tap on the home album (owner 2026-10-31: 「ラグがある。
    /// 高速で表示して」).
    private var derived: DerivedContent {
        let key = DerivedContent.Key(word: word, reader: L10n.lang, chunksShown: prefs.visible.contains(.usageChunks))
        if let hit = memo.content, hit.key == key { return hit }
        let lang = LanguageRules.resolveWordLanguage(stored: word?.language, headword: headword)
        var made = DerivedContent(key: key, learningLang: lang, chunks: [], shownExamples: [])
        memo.content = made   // `learningLang` below reads the language from here
        made.chunks = refinedChunks(extras?.usageChunks ?? [])
        memo.content = made
        made.shownExamples = makeShownExamples()
        memo.content = made
        return made
    }

    private func makeShownExamples() -> [(item: ExampleItem, hit: ChunkRules.ExampleHit?)] {
        let all = allExamples
        // With 「使い方チャンク」 hidden there is nothing to number against: every example, unnumbered.
        guard visibleSections.contains(.usageChunks) else { return all.map { (item: $0, hit: ChunkRules.ExampleHit?.none) } }
        let pairs = ChunkRules.chunkExamples(sentences: all.map(\.sentence), chunks: chunks, target: learningLang)
        if pairs.isEmpty { return all.map { (item: $0, hit: ChunkRules.ExampleHit?.none) } }
        return pairs.map { (item: all[$0.example], hit: Optional($0.hit)) }
    }
    private var examples: [ExampleItem] { shownExamples.map(\.item) }
    private var exampleHits: [ChunkRules.ExampleHit?] { shownExamples.map(\.hit) }
    /// The sections with something to show, for the jump chips (§0).
    private var jumpSections: [CardSection] { visibleSections.filter { hasContent($0) } }

    /// What 復習モード blurs (§9).
    private var reviewHide: ReviewHide { ReviewHide(rawValue: reviewHideRaw) ?? .translation }

    private var reviewMask: ReviewMask {
        ReviewMask(on: reviewOn, hide: reviewHide, shown: revealed) { key in
            withAnimation(.easeOut(duration: 0.25)) { _ = revealed.insert(key) }
        }
    }

    /// Every part 復習モード blurs on this page now (the count 「復習中 {1} / {2}」): the meaning, each chunk's translation
    /// and each example's translation — or each chunk and each example sentence — of the sections shown.
    private var reviewKeys: [String] {
        let shown = Set(jumpSections)
        var keys: [String] = []
        switch reviewHide {
        case .translation:
            if shown.contains(.meaning) { keys.append("meaning-tr") }
            if shown.contains(.usageChunks) {
                keys += chunks.indices.filter { !chunks[$0].ja.isEmpty }.map { "chunk-\($0)-tr" }
            }
            if shown.contains(.example) {
                keys += examples.indices.filter { !(examples[$0].translation ?? "").isEmpty }.map { "ex-\($0)-tr" }
            }
        case .target:
            if shown.contains(.usageChunks) { keys += chunks.indices.map { "chunk-\($0)-zh" } }
            if shown.contains(.example) { keys += examples.indices.map { "ex-\($0)-zh" } }
        }
        return keys
    }
    private var measures: [MeasureWord] { (extras?.measureWords ?? []).filter { !$0.word.isEmpty } }
    private var taiwanText: String { nonEmpty([extras?.taiwanNote, extras?.trivia, extras?.usageNote]) }
    private var forms: [(String, String)] {
        guard let f = extras?.forms else { return [] }
        return [(L("複数形"), f.plural), (L("過去形"), f.past), (L("過去分詞"), f.pastParticiple), (L("-ing 形"), f.ing),
                (L("三単現"), f.third), (L("比較級"), f.comparative), (L("最上級"), f.superlative)].filter { !$1.isEmpty }
    }
    private var kanjiParts: [KanjiPart] { (extras?.kanjiBreakdown ?? []).filter { !$0.kanji.trimmingCharacters(in: .whitespaces).isEmpty } }
    private var conjugations: [ConjugationRow] { (extras?.conjugation ?? []).filter { !$0.text.trimmingCharacters(in: .whitespaces).isEmpty } }
    private var counterWords: [CounterWord] { (extras?.counters ?? []).filter { !$0.word.isEmpty } }
    private var phrasals: [PhrasalVerb] { (extras?.phrasalVerbs ?? []).filter { !$0.phrase.isEmpty } }

    private func nonEmpty(_ parts: [String?]) -> String {
        parts.compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }.joined(separator: "\n\n")
    }

    private func hasContent(_ s: CardSection) -> Bool {
        switch s {
        case .meaning: !(word?.meaningJa ?? "").isEmpty
        case .example: !examples.isEmpty
        // Gone from the word page (owner 2026-10-15, `CardSection.isRemoved`), whatever an older card still holds.
        case .examplesExtra, .webImages, .pronunciationTips, .mnemonic, .etymology: false
        case .usageChunks: !chunks.isEmpty
        case .measureWords: !measures.isEmpty
        case .relatedWords: !(extras?.allRelated.isEmpty ?? true) || !(extras?.synonymDiff ?? "").isEmpty
        case .taiwanNote: learningLang == "zh-TW" && !taiwanText.isEmpty
        case .realUsage: !headword.isEmpty
        case .forms: !forms.isEmpty
        case .countability: extras?.countability != nil
        case .phrasalVerbs: !phrasals.isEmpty
        case .stress: !(extras?.stress?.syllables.isEmpty ?? true)
        case .cultureNote: !(extras?.cultureNote ?? "").isEmpty
        case .kanjiBreakdown: !kanjiParts.isEmpty
        case .conjugation: !conjugations.isEmpty
        case .politeness: !(extras?.politeness ?? "").isEmpty
        case .counters: !counterWords.isEmpty
        case .pitchAccent: !(extras?.pitchAccent ?? "").isEmpty
        case .wordOrigin: !(extras?.wordOrigin ?? "").isEmpty
        case .japanNote: !(extras?.japanNote ?? "").isEmpty
        case .coreNuance: extras?.coreNuance?.hasContent ?? false
        case .usageScenes: !(extras?.usageScenes ?? []).isEmpty
        case .wordContrast: (extras?.wordContrasts ?? []).contains { !$0.isSelf }
        case .charOrigin: extras?.charOrigin?.hasContent ?? false
        }
    }

    @ViewBuilder
    private func sectionView(_ s: CardSection) -> some View {
        sectionBody(s)
            // 「作り直す」 is Pro on the server (`runSectionRegen` refuses free accounts with 「項目の再生成は Pro 限定です」),
            // so like the web (`WordCard` canRegen = isPro) the button is only offered when the SERVER counts this
            // account as Pro. A StoreKit-only Pro is not enough until the server checks Apple purchases, and
            // while in-app purchase is unavailable web Pro does not unlock it either (`PlanStore.inAppPurchaseAvailable`).
            // Not for a catch still being saved (no word on the server yet).
            // Also for the developer (an admin account: the server lets admins write sections again too), and only for
            // the sections the server can write again (`CardSection.isRegenerable`; owner 2026-10-16: 「全部の項目を
            // 作り直せるように」).
            .environment(\.sectionRefresh, !s.isRegenerable || !(plan.serverGrantsPro || AdminAccess.shared.isAdmin)
                         || current.wordId.isEmpty
                         ? nil : SectionRefresh(running: refreshing.contains(s)) { regenerate(s) })
    }

    /// Web 「作り直す」 (regenerateCardSection): this one item is written again at the learner's level.
    private func regenerate(_ s: CardSection) {
        guard !refreshing.contains(s) else { return }
        guard AIConsent.shared.isGranted else { askAIConsent = true; return }
        Haptics.impact(.light)
        AppEvents.feature(.regenerate)
        let wordId = current.wordId
        withAnimation(.snappy) { _ = refreshing.insert(s) }
        Task {
            let ok = await dex.fillSection(wordId: wordId, section: s.rawValue, onlyIfEmpty: false, book: current.isBookOnly)
            await dex.reload(stickerId: current.id)
            // ↻ on the examples or chunks moves the word to the learner's band now (docs/sharing-rules.md S5): the other
            // of the two is then that band's — written here if the band has none yet.
            if ok, s == .example || s == .usageChunks {
                await dex.loadExplanation(wordId: wordId, target: word?.language ?? NativeAPI.targetLanguage)
            }
            withAnimation(.spring(response: 0.5, dampingFraction: 0.86)) { _ = refreshing.remove(s) }
            if ok { Haptics.success() } else { Haptics.warning(); showToast(L("作り直せませんでした。少し待ってからお試しください")) }
        }
    }

    @ViewBuilder
    private func sectionBody(_ s: CardSection) -> some View {
        switch s {
        case .meaning: meaningCard
        case .example:
            // The chunks' numbers only when 「使い方チャンク」 is shown too (a number with nothing to point at would puzzle).
            DetailExamplesCard(examples: examples, headword: headword,
                               chunks: visibleSections.contains(.usageChunks) ? chunks : [], hits: exampleHits,
                               known: SentenceReadings.known(headword: headword, pinyin: word?.pinyin, chunks: chunks),
                               language: learningLang, flash: flashExample)
        case .examplesExtra, .webImages, .pronunciationTips, .mnemonic, .etymology: EmptyView()
        case .usageChunks: chunkCard
        case .measureWords: measureCard(measures)
        case .relatedWords: relatedCard(extras?.allRelated ?? [])
        // 台湾メモ: a ruled notebook page, one sentence a paragraph (§7).
        case .taiwanNote:
            // The memo is a UILabel (fixed line height): UIKit views cannot be drawn into the regenerate dust's Metal
            // layer effect — the card showed SwiftUI's yellow "unsupported" sign instead of the text (CI 2026-10-25).
            SectionCard(title: s.title(for: learningLang), icon: s.icon, supportsLayerEffects: false) {
                RuledMemo(text: taiwanText)
            }
        case .realUsage: realUsageCard
        case .forms: formsCard
        case .countability: countabilityCard
        case .phrasalVerbs: phrasalCard
        case .stress: stressCard
        case .cultureNote: textCard(s.title, icon: s.icon, extras?.cultureNote ?? "")
        case .kanjiBreakdown: kanjiCard
        case .conjugation: conjugationCard
        case .politeness: textCard(s.title, icon: s.icon, extras?.politeness ?? "")
        case .counters: countersCard
        case .pitchAccent: textCard(s.title, icon: s.icon, extras?.pitchAccent ?? "")
        case .wordOrigin: textCard(s.title, icon: s.icon, extras?.wordOrigin ?? "")
        case .japanNote: textCard(s.title, icon: s.icon, extras?.japanNote ?? "")
        // 単語帳の語の詳しい解説 (owner 2026-11-30, `BookDeepViews.swift`).
        case .coreNuance:
            if let n = extras?.coreNuance {
                SectionCard(title: s.title, icon: s.icon) { CoreNuanceBody(nuance: n) }
            }
        case .usageScenes:
            if let scenes = extras?.usageScenes, !scenes.isEmpty {
                SectionCard(title: s.title, icon: s.icon) { UsageScenesBody(scenes: scenes) }
            }
        case .wordContrast:
            SectionCard(title: s.title, icon: s.icon) { WordContrastBody(items: extras?.wordContrasts ?? []) }
        case .charOrigin:
            if let o = extras?.charOrigin {
                // The why is drawn like 台湾メモ (`RuledMemo`), faded rather than turned to dust while ↻ writes it, as 台湾メモ is.
                SectionCard(title: s.title, icon: s.icon, supportsLayerEffects: false) { CharOriginBody(origin: o) }
            }
        }
    }

    /// extras.ts MAX_CHUNK_CHARS (8) / MAX_CHUNK_WORDS_EN (4 words, 28 chars) / MAX_CHUNK_CHARS_JA (12).
    private func tooLong(_ c: UsageChunk) -> Bool {
        switch learningLang {
        case "en":
            let words = c.parts.map(\.text).joined(separator: " ").split(separator: " ")
            return words.count > 4 || words.joined(separator: " ").count > 28
        case "ja": return c.text.count > 12
        default: return c.text.count > 8
        }
    }

    /// refineUsageChunks (extras.ts): drop measure-word patterns, sentences, too-long chunks, headword-only, duplicates; keep 5.
    private func refinedChunks(_ raw: [UsageChunk]) -> [UsageChunk] {
        var seen = Set<String>()
        var out: [UsageChunk] = []
        for r in raw where !r.parts.isEmpty {
            guard let c = refineOne(r) else { continue }
            if !seen.insert(c.text).inserted { continue }
            out.append(c)
            if out.count == 5 { break }
        }
        return out
    }

    /// One chunk in the shape the page shows it, or nil when it is not shown (the rules of `refinedChunks`, also for a
    /// pattern's formula).
    private func refineOne(_ r: UsageChunk) -> UsageChunk? {
        guard !r.parts.isEmpty else { return nil }
        let mwords = Set(measures.map(\.word))
        // The text that stands for the word in this chunk: the word, or the short form the chunk uses (C27, 雨傘 → 傘).
        let head = r.headForm(headword)
        // docs/chunk-rules.md: one word is one block (C7), a Mandarin adjective gets its degree word (C8).
        let c = UsageChunk(parts: ChunkRules.tidy(r.parts, headword: head, target: learningLang, reader: L10n.lang), ja: r.ja,
                           note: r.note, shortForm: head == headword ? nil : head, formula: r.formula)
        guard ChunkRules.isPattern(original: r.parts, tidied: c.parts) else { return nil }
        let text = c.text
        if tooLong(r) || text == headword || text == head { return nil }
        // R20: a chunk that does not contain the word it teaches ("很+甜" for 芒果) is not shown.
        if !LanguageRules.mentionsHeadword(c.parts.map(\.text).joined(separator: " "), headword: head, target: learningLang) { return nil }
        // C15: a pattern with a word cut out (嘴邊肉＋切) or a translation that copies the word (嘴邊肉をする).
        if ChunkRules.isBroken(c, headword: head, target: learningLang) { return nil }
        if text.contains(where: { "。！？!?".contains($0) }) { return nil }
        if c.parts.contains(where: { $0.pos.uppercased() == "M" || mwords.contains($0.text) }) { return nil }
        if mwords.contains(where: { !$0.isEmpty && text.contains($0) }) { return nil }
        return c
    }

    // MARK: - Headword edit & report

    private func saveHeadword() {
        let next = headDraft
        isSavingHead = true
        Task {
            defer { isSavingHead = false }
            do {
                try await dex.setHeadword(current, to: next)
                // Today's review round must not keep the old word as this card's answer (貓眼 → 門, 2026-10-15), even
                // when the reload after the change failed and the dex still holds the old sticker.
                let head = next.trimmingCharacters(in: .whitespacesAndNewlines)
                review?.headwordChanged(stickerId: current.id, to: head, reloaded: dex.sticker(id: current.id))
                Haptics.success()
                showToast(L("単語を直しました"))
            } catch {
                Haptics.warning()
                showToast((error as? LocalizedError)?.errorDescription ?? L("直せませんでした"))
            }
        }
    }

    /// Web AutoFillSections: visible sections that are still empty are written by the server in
    /// parallel (free, `only_if_empty`), then revealed together — never one by one popping in.
    private func autoFill() async {
        // A run cancelled midway (another word / language) returns without clearing: no skeletons left behind.
        filling = []
        // A catch still being saved has no word on the server yet: this runs again once it has (keyed on its id).
        guard !current.wordId.isEmpty else { return }
        // First this reader's own explanation (written in their display language); while it is being
        // written, the empty sections show as filling instead of another language's notes.
        let target = word?.language ?? NativeAPI.targetLanguage
        await dex.loadExplanation(wordId: current.wordId, target: target)
        // A whole explanation is being written for this reader: its sections arrive together.
        guard !Task.isCancelled, !dex.generatingWords.contains(current.wordId) else { return }
        // Writing the missing sections uses the AI: not without the consent (they stay empty, never "filling").
        guard AIConsent.shared.isGranted else { return }
        // 「例文」 shows the examples the card came with (the main one and `examples_extra`); more are never fetched here.
        // The textbook word's own sections (ニュアンス・似た語との違い・由来) only for a word read from a page whose explanation is
        // written (not a photo word, nor a free day's 11th word still without one — they cost an AI call each).
        let bookCardWritten = current.isBookOnly && (hasContent(.example) || hasContent(.usageChunks))
        let book = current.isBookOnly
        let missing = visibleSections.filter {
            !$0.isExternal && !hasContent($0) && Self.wantsAutoFill($0, extras: extras, partOfSpeech: word?.partOfSpeech)
                && (!$0.isBookDeep || bookCardWritten)
        }
        guard !missing.isEmpty else { return }
        let wordId = current.wordId
        guard !Task.isCancelled else { return }
        withAnimation(.easeOut(duration: 0.2)) { filling = Set(missing) }
        await withTaskGroup(of: Void.self) { group in
            for section in missing {
                group.addTask { @MainActor in
                    _ = await dex.fillSection(wordId: wordId, section: section.rawValue, onlyIfEmpty: true, book: book)
                }
            }
        }
        await dex.reload(stickerId: current.id)
        guard !Task.isCancelled else { return }
        withAnimation(.spring(response: 0.5, dampingFraction: 0.86)) { filling = [] }
    }

    /// Whether an empty visible section is filled in by the server (`regenerateCardSection` only_if_empty): only the
    /// sections still on the page.
    static func wantsAutoFill(_ s: CardSection, extras: WordExtras?, partOfSpeech: String? = nil) -> Bool {
        // Off the page, never asked for (their absence is not something to fill): 発音のコツ・覚え方・ネットの画像 and
        // 語源・部首 (owner 2026-10-15; the server stops writing them), and the extra examples — 「例文」 shows those the card
        // came with, and nothing ever fetches more on its own (owner 2026-10-15).
        guard !s.isRemoved else { return false }
        // 量詞 only for a noun (or a word whose part of speech is not known): a word read from a textbook page can be a verb
        // (刪減 V) — its empty 量詞 is right, and asking for one made the server fail (Sentry 2026-11-30).
        if s == .measureWords, !Self.mayCount(partOfSpeech) { return false }
        return true
    }

    /// The card's part of speech allows a measure word: a noun (N, Nb, Nc…) or none known (photo words, older cards).
    static func mayCount(_ partOfSpeech: String?) -> Bool {
        guard let p = partOfSpeech?.trimmingCharacters(in: .whitespaces), !p.isEmpty else { return true }
        return p.uppercased().hasPrefix("N") || p.contains("名詞") || p.lowercased().contains("noun")  // l10n-ignore
    }

    /// Web reportAndFixSection (item = auto): the AI finds the wrong item among what is on screen.
    /// What can be reported: the reading, the part of speech and every section shown with content.
    private var reportItems: [String] {
        // The textbook word's own sections are put right with ↻ (the report's fixer does not know them yet).
        ["pronunciation"] + visibleSections.filter { !$0.isExternal && !$0.isBookDeep && hasContent($0) }.map(\.rawValue)
    }

    private func reportAndFix(item: String = "auto") {
        guard AIConsent.shared.isGranted else { askAIConsent = true; return }
        let note = reportNote.trimmingCharacters(in: .whitespacesAndNewlines)
        let wordId = current.wordId
        let stickerId = current.id
        let candidates = reportItems
        isFixing = true
        Task {
            defer { isFixing = false }
            do {
                let r = try await dex.reportAndFix(wordId: wordId, item: item, candidates: candidates, note: note)
                // The fix is written to this reader's rows (and a wrong headword moves the sticker to another word):
                // read those again, or the page keeps what it showed (owner 2026-11-24).
                await dex.refreshAfterReport(stickerId: stickerId, wordId: wordId)
                Haptics.success()
                // web ReportButton: fixed / the AI found nothing (kept as a report) / recorded to be checked.
                let done = r.item ?? (item == "auto" ? nil : item)
                if r.fixed, let head = r.headword {
                    showToast(L("見出し語を「\(head)」に直しました"))
                } else if r.fixed, let done {
                    showToast(L("「\(Self.itemTitles(r.items, or: done))」を直しました"))
                } else if r.queued == true {
                    // Fixed after the answer once a second AI agrees: its result is read back, and the page is read again
                    // as soon as it is fixed (before 2026-11-24 it showed only the next time the word was opened).
                    showToast(L("報告を受け付けました。確かめて、正しければ自動で直します"))
                    if let reportId = r.reportId { Task { await followReport(reportId, stickerId: stickerId, wordId: wordId) } }
                } else if r.aiFailed == true {
                    showToast(L("報告を受け付けました。AIが応答せず、自動では直せませんでした"))
                } else if item == "auto" && done == nil {
                    showToast(L("AIは間違いを見つけられませんでした。報告として残しました"))
                } else {
                    showToast(L("報告を受け付けました。確かめてから直します"))
                }
            } catch {
                Haptics.warning()
                if let api = error as? APIError, case .server(let code, _) = api, code >= 500 {
                    // The server's AI did not answer (2026-10-14: the AI provider refused every call, and the
                    // learner saw only 「サーバーエラー（500）」).
                    showToast(L("AIが応答せず、直せませんでした。時間をおいてもう一度お試しください"))
                } else {
                    showToast((error as? LocalizedError)?.errorDescription ?? L("直せませんでした"))
                }
            }
        }
    }

    /// A report fixed after the answer: when its row says fixed, the page reads the word again and says so; when the
    /// second AI kept the card as it was, it says that instead (never a silent nothing).
    private func followReport(_ reportId: String, stickerId: String, wordId: String) async {
        guard let status = await dex.awaitReportOutcome(reportId: reportId) else { return }
        if status == "fixed" {
            await dex.refreshAfterReport(stickerId: stickerId, wordId: wordId)
            Haptics.success()
            showToast(L("報告の内容を確かめて、カードを直しました"))
        } else {
            showToast(L("確かめた結果、今の内容が正しいと判断しました。報告は開発者が確認します"))
        }
    }

    /// The titles of every fixed item, in the display language's list form (one report can fix two items).
    private static func itemTitles(_ items: [String]?, or one: String) -> String {
        let list = (items ?? []).filter { !$0.isEmpty }
        guard list.count > 1 else { return itemTitle(one) }
        return list.map { itemTitle($0) }.joined(separator: L10n.comma)
    }

    private static func itemTitle(_ item: String?) -> String {
        switch item {
        case "headword": L("見出し語")
        case "pronunciation": L("発音・読み")
        // No part of speech on iOS (owner 2026-10-20), and an item the app does not know is never shown by its key.
        case let key?: CardSection(rawValue: key)?.title ?? L("項目")
        default: L("項目")
        }
    }


    private func addSelfie(_ image: UIImage) async {
        isAddingSelfie = true
        defer { isAddingSelfie = false }
        do {
            if let eid = dex.savedEncounterId(shown) {
                try await dex.addEncounterSelfie(eid, image: image)
            } else {
                try await dex.addSelfie(to: current, image: image)
            }
            Haptics.success()
        } catch {
            Haptics.warning()
            showToast(L("保存できませんでした。もう一度お試しください。"))
        }
    }

    private func showToast(_ text: String) {
        withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) { toast = text }
        Task {
            try? await Task.sleep(for: .seconds(2.4))
            withAnimation(.easeOut(duration: 0.25)) { if toast == text { toast = nil } }
        }
    }

    private func highlighted(_ sentence: String) -> AttributedString {
        WordHighlight.marked(sentence, headword: headword)
    }

    /// 「使い方チャンク」 (§3, 版25): each chunk in its own grey box — its number (tap: the example that uses it), the
    /// blocks on one line, the speaker, the translation and the bulb with its one-line note — in the server's order, and
    /// the colours' names at the bottom (only the parts of speech that occur).
    private var chunkCard: some View {
        let coach = coachChunk
        return SectionCard(title: CardSection.usageChunks.title(for: learningLang), icon: CardSection.usageChunks.icon,
                           supportsLayerEffects: false) {
            VStack(alignment: .leading, spacing: 10) {
                ForEach(Array(chunks.enumerated()), id: \.offset) { i, c in
                    VStack(alignment: .leading, spacing: 6) {
                        // A textbook word's formula over its chunk (owner 2026-11-30: 「公式みたいにしたい」).
                        if let f = c.formula {
                            ChunkFormulaLine(formula: f, headword: c.headForm(headword))
                                .padding(.leading, 34)
                                .padding(.top, 2)
                        }
                        ChunkLineView(chunk: c, headword: c.headForm(headword), target: learningLang, number: i + 1,
                                      onNumber: numberAction(i), showCoach: coach == i,
                                      dismissCoach: { withAnimation(.easeOut(duration: 0.2)) { swapCoachSeen = true } },
                                      reviewKey: "chunk-\(i)")
                    }
                        .padding(.top, 10)
                        .padding(.bottom, 10)
                        .padding(.leading, 8)
                        .padding(.trailing, 12)
                        .background(Theme.secondary, in: .rect(cornerRadius: 18, style: .continuous))
                }
                if let short = shortFormNote {
                    Text(short)
                        .scaledFont(size: 13)
                        .foregroundStyle(Theme.muted)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 4)
                        .accessibilityIdentifier("chunks.shortForm")
                }
                chunkLegend
            }
        }
    }

    /// The first chunk with a dashed word, while the first-swap hint has not been seen (nil: no hint).
    private var coachChunk: Int? {
        // Never while the first tour runs (owner 2026-10-28: its black tip overlapped the tour's card).
        guard !swapCoachSeen, router.tour == .off else { return nil }
        return chunks.firstIndex { c in
            let head = c.headForm(headword)
            return c.parts.contains { p in
                ChunkRules.role(p, headword: head, target: learningLang) != .head
                    && ChunkRules.isSwappable(p, headword: head, target: learningLang)
            }
        }
    }

    /// The note under the chunks when one of them uses the word's short form (owner 2026-11-21, docs/chunk-rules.md C27):
    /// 「会話では「雨傘」を「傘」と短く言うのが自然です」. nil when every chunk uses the word itself.
    private var shortFormNote: AttributedString? {
        guard let short = chunks.lazy.map({ $0.headForm(headword) }).first(where: { $0 != headword }) else { return nil }
        // The two Mandarin words in the reader's sentence are drawn in Taiwan's glyphs (PR #58), the rest as the display language.
        var note = AttributedString(L("会話では「\(headword)」を「\(short)」と短く言うのが自然です"))
        for word in [headword, short] {
            var from = note.startIndex
            while from < note.endIndex, let r = note[from...].range(of: word) {
                note[r].languageIdentifier = TaiwanGlyphs.identifier
                from = r.upperBound
            }
        }
        return note
    }

    /// What a chunk's number does: go to the first example that uses that chunk and make its box glow (§3). nil when no
    /// shown example uses it.
    private func numberAction(_ chunk: Int) -> (() -> Void)? {
        guard visibleSections.contains(.example),
              let example = exampleHits.firstIndex(where: { $0?.chunk == chunk }) else { return nil }
        return {
            Haptics.selection()
            scrollTarget = "example-\(example)"
            withAnimation(.easeOut(duration: 0.2)) { flashExample = example }
            Task {
                try? await Task.sleep(for: .milliseconds(1200))
                if flashExample == example { withAnimation(.easeOut(duration: 0.3)) { flashExample = nil } }
            }
        }
    }

    /// The colours' names under the chunks: only the parts of speech of the boxed words that occur (the word itself and
    /// the glue are black, with no box, and are not named — §3).
    private var chunkLegend: some View {
        // 名詞 always (版25): the word itself is a noun (every word in the app is — owner 2026-10-20) and is blue in the
        // examples; then the parts of speech of the words used with it.
        let kinds = Set(chunks.flatMap { c in
            c.parts.filter { ChunkRules.role($0, headword: c.headForm(headword), target: learningLang) == .partner }
        }.map { ChunkKind(pos: $0.pos) }).union([.noun])
        let shown = ChunkKind.allCases.filter { kinds.contains($0) }
        return HStack(spacing: 12) {
            ForEach(shown, id: \.self) { k in
                HStack(spacing: 5) {
                    Circle().fill(k.ink).frame(width: 8, height: 8)
                    Text(k.label).scaledFont(size: 13).foregroundStyle(Theme.muted).lineLimit(1)
                }
            }
        }
        .padding(.top, 2)
        .accessibilityElement(children: .combine)
    }

    /// 「量詞」 (§5): a grey box per measure word — 一條 black and heavy, the word grey, on one line (smaller when long, never
    /// wrapped), the speaker on the characters' middle — and its note under it.
    private func measureCard(_ items: [MeasureWord]) -> some View {
        SectionCard(title: L("量詞"), icon: "number") {
            VStack(spacing: 10) {
                ForEach(items, id: \.word) { m in
                    // Shown as it is said, with the word itself: 一 + the measure word + the noun (「一份蛋糕」).
                    let said = m.word.hasPrefix("一") ? m.word : "一" + m.word  // l10n-ignore (target word)
                    let reading = m.word.hasPrefix("一") ? m.zhuyin : m.zhuyin.map { "ㄧ " + $0 }  // l10n-ignore (target word)
                    let pinyin = m.word.hasPrefix("一") ? m.pinyin : m.pinyin.map { "yī " + $0 }  // l10n-ignore (target word)
                    let scale = CGFloat(textScale)
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(alignment: .hanCenter, spacing: 12) {
                            ViewThatFits(in: .horizontal) {
                                measureLine(said, reading: reading, pinyin: pinyin, size: 26 * scale)
                                measureLine(said, reading: reading, pinyin: pinyin, size: 22 * scale)
                                measureLine(said, reading: reading, pinyin: pinyin, size: 18 * scale)
                                measureLine(said, reading: reading, pinyin: pinyin, size: 15 * scale)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            DetailSpeakButton(text: said + measuredNoun.noun)
                        }
                        if let n = m.note?.trimmingCharacters(in: .whitespacesAndNewlines), !n.isEmpty {
                            Text(n)
                                .scaledFont(size: 15)
                                .foregroundStyle(Theme.muted)
                                .lineSpacing(5)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .padding(.top, 12)
                    .padding(.bottom, 12)
                    .padding(.leading, 14)
                    .padding(.trailing, 12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Theme.secondary, in: .rect(cornerRadius: 20, style: .continuous))
                }
            }
        }
    }

    /// The thing the measure words count: the headword, or — for an old word saved with a number and measure word in
    /// front (一杯咖啡, typed as 「一杯のコーヒー」 before 2026-11-23) — the thing's own name, so 一杯 + 咖啡 never reads
    /// 「一杯 一杯咖啡」 (`MeasureCount`).
    private var measuredNoun: (noun: String, zhuyin: String?, pinyin: String?) {
        let cut = MeasureCount.noun(of: headword)
        guard cut.dropped > 0 else { return (headword, word?.readingZhuyin, word?.pinyin) }
        return (cut.noun, MeasureCount.dropSyllables(word?.readingZhuyin, cut.dropped),
                MeasureCount.dropSyllables(word?.pinyin, cut.dropped))
    }

    /// 「一份」 and the word it counts, side by side on one line, each with its reading as the headword draws it.
    private func measureLine(_ said: String, reading: String?, pinyin: String?, size: CGFloat) -> some View {
        // Both at one size, so the characters and their readings stand on the same lines (owner 2026-10-20); weight and
        // colour tell them apart.
        let counted = measuredNoun
        return HStack(alignment: .bottom, spacing: size * 0.25) {
            RubyWord(text: said, zhuyin: reading, pinyin: pinyin, size: size, weight: .heavy)
            RubyWord(text: counted.noun, zhuyin: counted.zhuyin, pinyin: counted.pinyin, size: size, weight: .regular,
                     color: Theme.muted)
        }
        .fixedSize()
    }

    /// 「類義語・反義語・関連語」 (§6): each word under its kind's coloured tag, in a grey box — the word and its reading, its
    /// short meaning to its right, the speaker at the far right — and how it differs under it. No bulb.
    private func relatedCard(_ items: [RelatedWord]) -> some View {
        let order = ["syn", "ant", "rel"]
        let rows = order.flatMap { kind in items.filter { $0.kind == kind } }
        let diff = (extras?.synonymDiff ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return SectionCard(title: L("類義語・反義語・関連語"), icon: "point.3.connected.trianglepath.dotted") {
            VStack(alignment: .leading, spacing: 12) {
                // The word itself on top (owner 2026-12-01: 「関連語の項目の一番上に該当の単語を配置して」), tinted like the
                // headword's row in 似た語との違い; the others say how they differ from it.
                relatedSelfRow
                ForEach(Array(rows.enumerated()), id: \.offset) { _, r in
                    relatedRow(r)
                }
                // How the near-synonyms differ.
                if !diff.isEmpty {
                    SentenceRows(text: diff, color: Theme.muted)
                }
            }
        }
    }

    /// The kind's colours (§6): text and tag fill, light and dark.
    private static func relatedColors(_ kind: String) -> (ink: Color, fill: Color) {
        switch kind {
        case "syn": (Color(light: 0x12805C, dark: 0x4CD49A), Color(light: 0xE3F5EC, dark: 0x0F2E22))
        case "ant": (Color(light: 0xC2410C, dark: 0xFF9A5C), Color(light: 0xFFEDE3, dark: 0x36190B))
        default: (Color(light: 0x6D4AC9, dark: 0xB49BFF), Color(light: 0xEFEAFB, dark: 0x241B3F))
        }
    }

    private func relatedRow(_ r: RelatedWord) -> some View {
        let colors = Self.relatedColors(r.kind)
        let label = r.kind == "syn" ? L("類義語") : r.kind == "ant" ? L("反義語") : L("関連語")
        let size = 24 * CGFloat(textScale)
        return VStack(alignment: .leading, spacing: 4) {
            Text(label)
                .scaledFont(size: 12, weight: .bold)
                .foregroundStyle(colors.ink)
                .padding(.horizontal, 9)
                .padding(.vertical, 2)
                .background(colors.fill, in: .rect(cornerRadius: 7, style: .continuous))
                .padding(.leading, 2)
            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .hanCenter, spacing: 16) {
                    ViewThatFits(in: .horizontal) {
                        relatedWord(r, size: size)
                        relatedWord(r, size: size * 0.85)
                        relatedWord(r, size: size * 0.7)
                    }
                    .layoutPriority(1)
                    if !r.gloss.isEmpty {
                        Text(r.gloss)  // lang-ok: ReaderLanguage.clean (related_words gloss)
                            .scaledFont(size: 15, weight: .medium)
                            .foregroundStyle(Theme.muted)
                            .lineLimit(2)
                            .minimumScaleFactor(0.85)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    } else {
                        Spacer(minLength: 0)
                    }
                    DetailSpeakButton(text: r.word, style: .small)
                }
                if !r.note.isEmpty {
                    Text(r.note)
                        .scaledFont(size: 14)
                        .foregroundStyle(Theme.muted)
                        .lineSpacing(5)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(.top, 12)
            .padding(.bottom, 12)
            .padding(.leading, 14)
            .padding(.trailing, 12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.secondary, in: .rect(cornerRadius: 14, style: .continuous))
        }
        .accessibilityElement(children: .contain)
    }

    /// The headword's own row at the top of 関連語: the word, its meaning, and where it stands against the others
    /// (`related_self_note`; older cards have none — the word and its meaning only).
    private var relatedSelfRow: some View {
        let size = 24 * CGFloat(textScale)
        let me = RelatedWord(word: headword, kind: "syn", note: extras?.relatedSelfNote ?? "",
                             reading: word?.readingZhuyin ?? "", gloss: word?.meaningJa ?? "")
        return VStack(alignment: .leading, spacing: 4) {
            Text(L("この単語"))
                .scaledFont(size: 12, weight: .bold)
                .foregroundStyle(Theme.primary)
                .padding(.horizontal, 9)
                .padding(.vertical, 2)
                .background(Theme.primary.opacity(0.12), in: .rect(cornerRadius: 7, style: .continuous))
                .padding(.leading, 2)
            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .hanCenter, spacing: 16) {
                    ViewThatFits(in: .horizontal) {
                        relatedWord(me, size: size, color: Theme.primary)
                        relatedWord(me, size: size * 0.85, color: Theme.primary)
                        relatedWord(me, size: size * 0.7, color: Theme.primary)
                    }
                    .layoutPriority(1)
                    if !me.gloss.isEmpty {
                        Text(me.gloss)  // lang-ok: ReaderLanguage.clean (the word's own meaning)
                            .scaledFont(size: 15, weight: .medium)
                            .foregroundStyle(Theme.muted)
                            .lineLimit(2)
                            .minimumScaleFactor(0.85)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    } else {
                        Spacer(minLength: 0)
                    }
                    DetailSpeakButton(text: headword, style: .small)
                }
                if !me.note.isEmpty {
                    Text(me.note)  // lang-ok: reader-language prose (server related_self_note)
                        .scaledFont(size: 14)
                        .foregroundStyle(Theme.foreground)
                        .lineSpacing(5)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(.top, 12)
            .padding(.bottom, 12)
            .padding(.leading, 14)
            .padding(.trailing, 12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.primary.opacity(0.08), in: .rect(cornerRadius: 14, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Theme.primary.opacity(0.35), lineWidth: 1))
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("related.self")
    }

    @ViewBuilder
    private func relatedWord(_ r: RelatedWord, size: CGFloat, color: Color = Theme.foreground) -> some View {
        if learningLang.hasPrefix("zh") {
            RubyWord(text: r.word, zhuyin: r.reading.isEmpty ? nil : r.reading, size: size, weight: .bold, color: color)
        } else {
            ZhuyinWordView(headword: r.word, zhuyin: r.reading.isEmpty ? nil : r.reading, size: size, weight: .bold,
                           color: color, language: learningLang)
                .fixedSize()
        }
    }

    // MARK: - English sections

    private var formsCard: some View {
        SectionCard(title: CardSection.forms.title, icon: CardSection.forms.icon) {
            VStack(spacing: 0) {
                ForEach(Array(forms.enumerated()), id: \.offset) { i, row in
                    HStack(spacing: 12) {
                        Text(row.0).scaledFont(size: 14).foregroundStyle(Theme.muted)
                            .frame(width: 118, alignment: .leading)
                        Text(row.1).scaledFont(size: 20, weight: .semibold).foregroundStyle(Theme.foreground)
                        Spacer(minLength: 0)
                        PronounceCircle(text: row.1, size: 36)
                    }
                    .padding(.vertical, 10)
                    if i < forms.count - 1 { Divider().overlay(Theme.border) }
                }
            }
        }
    }

    private var countabilityCard: some View {
        let c = extras?.countability
        let kind: String = switch c?.kind ?? "" {
        case "uncountable": L("数えられない（不可算）")
        case "both": L("意味によって両方")
        default: L("数えられる（可算）")
        }
        return SectionCard(title: CardSection.countability.title, icon: CardSection.countability.icon) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    Text(kind)
                        .scaledFont(size: 15, weight: .semibold).foregroundStyle(Theme.primaryInk)
                        .padding(.horizontal, 12).padding(.vertical, 6)
                        .background(Theme.primary.opacity(0.1), in: Capsule())
                    if let a = c?.article.trimmingCharacters(in: .whitespaces), !a.isEmpty {
                        // The server sends either the bare article ("an") or the whole phrase ("a coffee").
                        let phrase = a.localizedCaseInsensitiveContains(headword) ? a : "\(a) \(headword)"
                        Text(phrase).scaledFont(size: 20, weight: .semibold).foregroundStyle(Theme.foreground)
                    }
                }
                if let n = c?.note, !n.isEmpty {
                    SentenceRows(text: n, color: Theme.muted)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var phrasalCard: some View {
        SectionCard(title: CardSection.phrasalVerbs.title, icon: CardSection.phrasalVerbs.icon) {
            VStack(spacing: 10) {
                ForEach(phrasals, id: \.phrase) { p in
                    HStack(alignment: .top, spacing: 12) {
                        VStack(alignment: .leading, spacing: 6) {
                            Text(p.phrase).scaledFont(size: 20, weight: .bold).foregroundStyle(Theme.foreground)
                            if !p.meaning.isEmpty { Text(p.meaning).scaledFont(size: 15).foregroundStyle(Theme.muted) }
                            if !p.example.isEmpty, p.example.isIn(target: "en") {
                                Text(p.example).scaledFont(size: 15).italic().foregroundStyle(Theme.foreground.opacity(0.85))
                            }
                        }
                        Spacer(minLength: 0)
                        PronounceCircle(text: p.example.isEmpty ? p.phrase : p.example, size: 40)
                    }
                    .padding(16)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Theme.secondary, in: .rect(cornerRadius: 22, style: .continuous))
                }
            }
        }
    }

    /// The syllables with the stressed one large and in colour (PREsent / preSENT).
    private var stressCard: some View {
        let st = extras?.stress
        let sy = st?.syllables ?? []
        return SectionCard(title: CardSection.stress.title, icon: CardSection.stress.icon) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .lastTextBaseline, spacing: 4) {
                    ForEach(Array(sy.enumerated()), id: \.offset) { i, part in
                        let primary = i == st?.primary
                        let secondary = i == st?.secondary
                        Text(primary ? part.uppercased() : part)
                            .scaledFont(size: primary ? 30 : 22, weight: primary ? .heavy : (secondary ? .semibold : .regular))
                            .foregroundStyle(primary ? Theme.primaryInk : Theme.foreground.opacity(secondary ? 0.85 : 0.6))
                        if i < sy.count - 1 { Text("·").scaledFont(size: 20).foregroundStyle(Theme.muted) }
                    }
                    Spacer(minLength: 0)
                    PronounceCircle(text: headword, size: 40)
                }
                if let n = st?.note, !n.isEmpty {
                    SentenceRows(text: n, color: Theme.muted)
                }
            }
        }
    }

    // MARK: - Japanese sections

    /// Each kanji large, with its meaning and on / kun readings (生活 = せい / 生まれる = う / 生ビール = なま).
    private var kanjiCard: some View {
        SectionCard(title: CardSection.kanjiBreakdown.title, icon: CardSection.kanjiBreakdown.icon) {
            VStack(spacing: 10) {
                ForEach(Array(kanjiParts.enumerated()), id: \.offset) { _, k in
                    HStack(alignment: .center, spacing: 16) {
                        Text(k.kanji)
                            .font(.system(size: 40, weight: .bold))
                            .foregroundStyle(Theme.foreground)
                            .frame(width: 64, height: 64)
                            .background(Theme.card, in: .rect(cornerRadius: 16, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(Theme.border))
                        VStack(alignment: .leading, spacing: 5) {
                            if !k.meaning.isEmpty {
                                Text(k.meaning).scaledFont(size: 17, weight: .semibold).foregroundStyle(Theme.foreground)
                            }
                            if !k.on.isEmpty { readingRow(L("音読み"), k.on) }
                            if !k.kun.isEmpty { readingRow(L("訓読み"), k.kun) }
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(14)
                    .background(Theme.secondary, in: .rect(cornerRadius: 22, style: .continuous))
                }
            }
        }
    }

    private func readingRow(_ label: String, _ value: String) -> some View {
        HStack(spacing: 8) {
            Text(label).scaledFont(size: 12, weight: .semibold).foregroundStyle(Theme.muted)
                .padding(.horizontal, 7).padding(.vertical, 2)
                .background(Theme.card, in: Capsule())
            Text(value).scaledFont(size: 15).foregroundStyle(Theme.foreground.opacity(0.85))
        }
    }

    private var conjugationCard: some View {
        SectionCard(title: CardSection.conjugation.title, icon: CardSection.conjugation.icon) {
            VStack(spacing: 0) {
                ForEach(Array(conjugations.enumerated()), id: \.offset) { i, row in
                    HStack(spacing: 12) {
                        Text(row.form).scaledFont(size: 14).foregroundStyle(Theme.muted)
                            .frame(width: 118, alignment: .leading)
                        Text(row.text).scaledFont(size: 20, weight: .semibold).foregroundStyle(Theme.foreground)
                        Spacer(minLength: 0)
                        PronounceCircle(text: row.text, size: 36)
                    }
                    .padding(.vertical, 10)
                    if i < conjugations.count - 1 { Divider().overlay(Theme.border) }
                }
            }
        }
    }

    private var countersCard: some View {
        SectionCard(title: CardSection.counters.title, icon: CardSection.counters.icon) {
            VStack(spacing: 10) {
                ForEach(counterWords, id: \.word) { c in
                    HStack(alignment: .center, spacing: 12) {
                        VStack(alignment: .leading, spacing: 8) {
                            ZhuyinWordView(headword: c.word, zhuyin: c.reading, size: 32, weight: .heavy, language: "ja")
                            if !c.note.isEmpty {
                                Text(c.note).scaledFont(size: 15).foregroundStyle(Theme.muted).lineSpacing(4)
                            }
                        }
                        Spacer(minLength: 0)
                        PronounceCircle(text: c.word, size: 50)
                    }
                    .padding(.horizontal, 18)
                    .padding(.vertical, 16)
                    .background(Theme.secondary, in: .rect(cornerRadius: 26, style: .continuous))
                }
            }
        }
    }

    /// The prose sections: one sentence per row with a thin line under each, instead of one block of prose (owner
    /// 2026-10-14: 「読みやすいように文の下に線に書いて」). `ruled` false: the rows without the lines and with the tight
    /// spacing the prose had before the lines came (台湾メモ, owner 2026-10-15: without its lines the ruled rows' gaps
    /// read as 「行間が広すぎる」).
    private func textCard(_ title: String, icon: String, _ body: String, ruled: Bool = true) -> some View {
        SectionCard(title: title, icon: icon) {
            SentenceRows(text: body, ruled: ruled)
        }
    }

    /// Prose cut into sentences (`Sentences.split`, Utilities/Sentences.swift).
    static func sentences(_ text: String) -> [String] { Sentences.split(text) }

    /// The language whose sites the links open. Old rows have no `language`: then the headword's script
    /// decides (kana → ja, Han → zh-TW, Latin → en), so a Mandarin word never opens English dictionaries
    /// just because the learner now studies English. A Han-only headword is Japanese only for a Japanese
    /// learner (kanji words fit both); a headword with no telling script falls back to the learning language.
    private var linkLanguage: String {
        if let stored = word?.language?.trimmingCharacters(in: .whitespaces), !stored.isEmpty { return stored }
        let c = LanguageRules.counts(headword)
        if c.kana > 0 { return "ja" }
        if c.han > 0 { return NativeAPI.targetLanguage == "ja" ? "ja" : "zh-TW" }
        if c.latin > 0 { return "en" }
        return NativeAPI.targetLanguage
    }

    /// real-usage-links.ts: where native speakers of the learning language actually use the word. Each with its service's
    /// icon (§8: YouTube, Threads and Google with their own marks; Dcard, the MOE dictionary and YouGlish drawn plainly).
    private var realUsageLinks: [UsageLink] {
        let q = headword.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? headword
        let path = headword.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? headword
        switch linkLanguage {
        case "en":
            return [
                UsageLink(icon: .youtube, label: L("YouTubeで聞く"), url: "https://www.youtube.com/results?search_query=\(q)&sp=EgIQAQ%253D%253D&gl=US&hl=en"),
                UsageLink(icon: .youglish, label: L("YouGlishで聞く"), url: "https://youglish.com/pronounce/\(path)/english/us"),
                UsageLink(icon: .generic("💬"), label: L("Redditで見る"), url: "https://www.reddit.com/search/?q=\(q)"),
                UsageLink(icon: .generic("📷"), label: L("Instagram で見る"), url: "https://www.instagram.com/explore/tags/\(path)/"),
                UsageLink(icon: .google, label: L("英語のサイトで検索"), url: "https://www.google.com/search?q=\(q)&hl=en&gl=US&cr=countryUS&lr=lang_en"),
                UsageLink(icon: .generic("📖"), label: "Merriam-Webster", url: "https://www.merriam-webster.com/dictionary/\(path)"),  // l10n-ignore (name)
            ]
        case "ja":
            return [
                UsageLink(icon: .youtube, label: L("YouTubeで聞く"), url: "https://www.youtube.com/results?search_query=\(q)&sp=EgIQAQ%253D%253D&gl=JP&hl=ja"),
                UsageLink(icon: .youglish, label: L("YouGlishで聞く"), url: "https://youglish.com/pronounce/\(path)/japanese"),
                UsageLink(icon: .generic("💬"), label: L("Xで見る"), url: "https://x.com/search?q=\(q)&lang=ja"),
                UsageLink(icon: .generic("🙋"), label: L("Yahoo!知恵袋で見る"), url: "https://chiebukuro.yahoo.co.jp/search?p=\(q)"),
                UsageLink(icon: .google, label: L("日本のサイトで検索"), url: "https://www.google.com/search?q=\(q)&hl=ja&gl=JP&cr=countryJP&lr=lang_ja"),
                UsageLink(icon: .generic("📖"), label: L("Weblio辞書"), url: "https://www.weblio.jp/content/\(path)"),
                UsageLink(icon: .generic("📚"), label: L("コトバンク"), url: "https://kotobank.jp/search?q=\(q)"),
                UsageLink(icon: .generic("🔎"), label: "Jisho.org", url: "https://jisho.org/search/\(path)"),
            ]
        default:
            // 「台湾のサイトで検索」 is 「Google検索」 now (§8); the search is the same (Taiwan's results).
            return [
                UsageLink(icon: .youtube, label: L("YouTubeで聞く"), url: "https://www.youtube.com/results?search_query=\(q)&sp=EgIQAQ%253D%253D&gl=TW&hl=zh-TW"),
                UsageLink(icon: .google, label: L("Google検索"), url: "https://www.google.com/search?q=\(q)&hl=zh-TW&gl=TW&cr=countryTW&lr=lang_zh-TW"),
                UsageLink(icon: .threads, label: L("Threadsで見る"), url: "https://www.threads.com/search?q=\(q)"),
                UsageLink(icon: .dcard, label: L("Dcardで見る"), url: "https://www.dcard.tw/search?query=\(q)"),
                UsageLink(icon: .youglish, label: L("YouGlishで聞く"), url: "https://youglish.com/pronounce/\(path)/chinese/tw"),
                UsageLink(icon: .moe, label: L("教育部の国語辞典"), url: "https://dict.concised.moe.edu.tw/search.jsp?word=\(q)"),
            ]
        }
    }

    /// 「実際の使われ方」 in two columns (§8).
    private var realUsageCard: some View {
        SectionCard(title: L("実際の使われ方"), icon: "film") {
            UsageLinkGrid(links: realUsageLinks)
        }
    }

    /// 「保存待ち」: why the save failed (the real kind of failure, `SaveFailure`), that the word is kept, and 「もう一度保存」.
    private var unsavedBanner: some View {
        let running = dex.isRetrying(current.id)
        let reason = L10n.readerSafe(dex.unsavedReason(current.id) ?? "", fallback: "")
        return VStack(alignment: .leading, spacing: 8) {
            Label(L("まだ保存できていません"), systemImage: "icloud.and.arrow.up")
                .scaledFont(size: 16, weight: .bold)
                .foregroundStyle(Theme.foreground)
            if !reason.isEmpty {
                Text(reason)
                    .scaledFont(size: 14)
                    .foregroundStyle(Theme.foreground.opacity(0.85))
                    .fixedSize(horizontal: false, vertical: true)
            }
            Text(L("この単語は図鑑に残してあります。つながると自動でもう一度保存します。"))
                .scaledFont(size: 13)
                .foregroundStyle(Theme.muted)
                .fixedSize(horizontal: false, vertical: true)
            Button {
                retrySave()
            } label: {
                HStack(spacing: 8) {
                    if running { ProgressView().controlSize(.small).tint(.white) } else { Image(systemName: "arrow.clockwise") }
                    Text(running ? L("保存しています…") : L("もう一度保存"))
                }
                .scaledFont(size: 15, weight: .semibold)
                .foregroundStyle(.white)
                .padding(.horizontal, 18)
                .frame(minHeight: 44)
                .background(Theme.primary, in: Capsule())
            }
            .buttonStyle(PressableStyle(scale: 0.96))
            .disabled(running)
            .accessibilityIdentifier("detail.retrySave")
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.accent.opacity(0.6), in: .rect(cornerRadius: 22, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).stroke(Theme.primary.opacity(0.35), lineWidth: 1))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("detail.unsaved")
    }

    /// 「もう一度保存」: the same save again (`DexStore.retryUnsaved`); done, the page turns into the saved word in place.
    private func retrySave() {
        let id = current.id
        Task {
            do {
                try await dex.retryUnsaved(stickerId: id)
                dex.refreshPending()
                Haptics.success()
                showToast(L("図鑑に保存しました"))
            } catch is CancellationError {
                // Already being saved (the automatic retry).
            } catch {
                Haptics.warning()
                showToast(L("まだ保存できていません：\(SaveFailure.message(for: error))"))
            }
        }
    }

    /// The bottom of the page: 報告 beside 削除 (as on the web). The 「〇日前にキャッチしました」 line is gone, and
    /// 写真を替える (owner 2026-10-11) and 自撮りを撮る (owner 2026-10-14) moved into the long-press photo sheet.
    private var footer: some View {
        VStack(alignment: .leading, spacing: 12) {
            if isAddingSelfie {
                Label(L("保存しています…"), systemImage: "camera")
                    .scaledFont(size: 14, weight: .semibold)
                    .foregroundStyle(Theme.muted)
            }
            if isReplacing {
                Label(L("替えています…"), systemImage: "photo.badge.arrow.down")
                    .scaledFont(size: 14, weight: .semibold)
                    .foregroundStyle(Theme.muted)
            }
            HStack(spacing: 10) {
                Spacer()
                if !isSample { reportMenu }
                Button { confirmDelete = true } label: {
                    Label(L("削除"), systemImage: "trash")
                        .scaledFont(size: 16, weight: .semibold)
                        .foregroundStyle(Theme.destructive)
                        .padding(.horizontal, 20)
                        .frame(minHeight: 48)
                        .background(Theme.destructive.opacity(0.08), in: Capsule())
                        .overlay(Capsule().stroke(Theme.destructive.opacity(0.3), lineWidth: 1))
                }
                .buttonStyle(PressableStyle(scale: 0.95))
                // A 「保存待ち」 word can be thrown away (it was never saved); one being saved right now cannot.
                .disabled(isProvisional && !isUnsaved)
            }
        }
        .padding(.top, 6)
    }

    /// 写真を替える (from the long-press photo sheet): upload + web replaceStickerPhoto; the new photo is cut out too.
    private func replacePhoto(_ item: PhotosPickerItem) async {
        guard let data = try? await item.loadTransferable(type: Data.self),
              let img = await ImageTools.downsampledInBackground(data) else {
            showToast(L("写真を読み込めませんでした。"))
            return
        }
        isReplacing = true
        defer { isReplacing = false }
        // The photo on screen: the first one, or a later one (its own record).
        let eid = dex.savedEncounterId(shown)
        do {
            if let eid {
                try await dex.replaceEncounterPhoto(eid, with: img)
            } else {
                try await dex.replacePhoto(current, with: img)
            }
            Haptics.success()
            showToast(L("写真を替えました"))
            if let lifted = await CutoutService.liftSubject(from: img) {
                if let eid {
                    try? await dex.addEncounterCutout(eid, image: lifted)
                } else {
                    try? await dex.addCutout(to: current, image: lifted)
                }
            }
        } catch {
            Haptics.warning()
            showToast((error as? LocalizedError)?.errorDescription ?? L("写真を替えられませんでした"))
        }
    }

}

/// A selfie's cut-out — its people and the thing they hold — made on this phone (`SelfieCutouts`, kept in the image
/// cache only). A cut-out the system emptied from the cache is made again.
struct SelfieCutoutImage: View {
    let path: String
    var onLoad: ((CGSize) -> Void)? = nil

    @State private var image: UIImage?

    var body: some View {
        Group {
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .transition(.opacity)
            } else {
                Color.clear
            }
        }
        .task(id: "\(path)|\(SelfieCutouts.shared.revision)") {
            let key = SelfieCutouts.key(for: path)
            if let hit = ImageCache.shared.image(for: key) {
                image = hit
                onLoad?(hit.size)
                return
            }
            if let kept = await ImageCache.shared.cached(for: key) {
                withAnimation(.easeOut(duration: 0.25)) { image = kept }
                onLoad?(kept.size)
            } else {
                SelfieCutouts.shared.forget(path)
            }
        }
    }
}

/// The original photo, full screen (a tap on the word page's picture). The ✕, a tap, or a swipe down closes it.
struct OriginalPhotoViewer: View {
    let path: String?
    let url: URL?

    @Environment(\.dismiss) private var dismiss
    @State private var drag: CGFloat = 0

    var body: some View {
        ZStack(alignment: .topTrailing) {
            Color.black
                .opacity(1 - Double(min(0.6, abs(drag) / 500)))
                .ignoresSafeArea()
            StickerImage(path: path, url: url, contentMode: .fit)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .offset(y: drag)
                .contentShape(Rectangle())
                .onTapGesture { dismiss() }
                .gesture(
                    DragGesture(minimumDistance: 12)
                        .onChanged { v in drag = v.translation.height }
                        .onEnded { v in
                            if abs(v.translation.height) > 110 || abs(v.predictedEndTranslation.height) > 260 {
                                dismiss()
                            } else {
                                withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) { drag = 0 }
                            }
                        }
                )
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(L("元の写真"))
                .accessibilityAddTraits(.isImage)
            Button { dismiss() } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 44, height: 44)
                    .background(.white.opacity(0.18), in: Circle())
            }
            .buttonStyle(PressableStyle(scale: 0.9))
            .padding(.trailing, 16)
            .padding(.top, 8)
            .accessibilityLabel(L("閉じる"))
            .accessibilityIdentifier("detail.original.close")
        }
        .accessibilityAction(.escape) { dismiss() }
    }
}

/// The section's 「作り直す」 button (set by the word page; the links card has none).
struct SectionRefresh {
    var running: Bool
    var action: () -> Void
}

extension EnvironmentValues {
    @Entry var sectionRefresh: SectionRefresh? = nil
    /// The word page's width when the screen it is drawn on is not its window: `DuoCanvas` draws iPhone Duo's inner
    /// screen inside the simulator's narrower window, where `containerRelativeFrame` took the window's width. nil = the
    /// screen's width, as in the app.
    @Entry var pageWidthOverride: CGFloat? = nil
}

/// The word page's column exactly as wide as its screen (`containerRelativeFrame`), or `width` when one is given.
private struct PageColumnWidth: ViewModifier {
    let width: CGFloat?
    /// One of the two pages side by side: the column fills it.
    var fill = false

    @ViewBuilder
    func body(content: Content) -> some View {
        // The cards at most a reading column wide, in the middle (iPhone Duo held sideways, `readableColumn()`).
        if fill, let width {
            content.frame(width: width)
        } else if let width {
            content.frame(maxWidth: ScreenOrientation.readableWidth).frame(width: width)
        } else {
            content.frame(maxWidth: ScreenOrientation.readableWidth).containerRelativeFrame(.horizontal)
        }
    }
}

/// Explanatory prose, one sentence per row with a hairline under each (`Sentences.split`). Each row may break between
/// any two Japanese / Chinese characters (`Sentences.wrappable`), so a line fills the card's width instead of moving a
/// whole word down early. VoiceOver reads the sentence as written.
/// The line under each row is two device pixels (`hairline`): a one-pixel line (½ pt on an iPad) that fell between two
/// pixel rows was drawn as two faint half-pixels and vanished on the light card, so on the owner's iPad some sentences
/// of 台湾メモ had no line (2026-10-15). The spacing between the ruled sentences stays as it was.
struct SentenceRows: View {
    let text: String
    var size: CGFloat = 15
    var color: Color = Theme.foreground.opacity(0.9)
    /// The line under each sentence. 台湾メモ has none (owner 2026-10-15), and without the lines its rows sit as close
    /// as the prose block did before the lines came (`tightPadding`; owner 2026-10-15 evening: 「行間が広すぎる」 — the
    /// ruled rows' 10 pt above and below each sentence read as empty gaps once the lines were gone).
    var ruled: Bool = true
    @Environment(\.displayScale) private var displayScale

    /// Above and below each sentence: room for the line between ruled rows; next to nothing without the lines.
    static let ruledPadding: CGFloat = 10
    static let tightPadding: CGFloat = 2

    var body: some View {
        let lines = Sentences.split(text)
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                Text(Sentences.wrappable(line))
                    .scaledFont(size: size)
                    .foregroundStyle(color)
                    .lineSpacing(5)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.vertical, ruled ? Self.ruledPadding : Self.tightPadding)
                    .overlay(alignment: .bottom) {
                        if ruled { Rectangle().fill(Theme.border).frame(height: Self.hairline(displayScale)) }
                    }
                    .accessibilityLabel(line)
                    .accessibilityIdentifier("sentence.row")
            }
        }
    }

    /// Two device pixels: at least one whole pixel is covered wherever the line lands (1 pt on an iPad, ⅔ pt on a
    /// 3× iPhone).
    static func hairline(_ scale: CGFloat) -> CGFloat { 2 / max(1, scale) }
}

/// White section card with a blue round icon and title (card-sections + section-icon.ts). 版25 (§1): corner 24, inside
/// 16, a 34 pt icon and a 17 pt title, 12 pt above the content.
struct SectionCard<Content: View>: View {
    let title: String
    let icon: String
    var supportsLayerEffects: Bool = true
    /// A small control at the heading's right, before 「作り直す」.
    var accessory: AnyView? = nil
    /// The section is still being written (`SectionSkeleton`): the blue-white light runs round it (`waitBeam`).
    var waiting: Bool = false
    @ViewBuilder let content: Content
    @Environment(\.sectionRefresh) private var refresh

    var body: some View {
        let _ = UITestTrace.tick("SectionCard")
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                Image(systemName: icon)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 34, height: 34)
                    .background(Theme.primary, in: Circle())
                    .accessibilityHidden(true)
                Text(title)
                    .scaledFont(size: 17, weight: .bold)
                    .foregroundStyle(Theme.foreground)
                    .lineLimit(2)
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                if let accessory { accessory }
                if let refresh {
                    Button(action: refresh.action) {
                        // The button's mark crossfades while the section is being written (the reference video's
                        // label change).
                        Image(systemName: refresh.running ? "sparkles" : "arrow.triangle.2.circlepath")
                            .font(.system(size: 17, weight: .medium))
                            .foregroundStyle(refresh.running ? Theme.primary : Theme.muted.opacity(0.75))
                            .contentTransition(.symbolEffect(.replace))
                            .animation(.easeInOut(duration: 0.3), value: refresh.running)
                            .frame(width: 44, height: 44)
                    }
                    .disabled(refresh.running)
                    .accessibilityLabel(L("\(title)を作り直す"))
                    .accessibilityIdentifier("section.regenerate")
                }
            }
            // The old content breaks into dust, the new gathers back (`RegenDust`, owner 2026-10-16).
            // UIKit-backed controls (including the chunk wheel) cannot render into a Metal
            // layerEffect, even when its isEnabled argument is false. Keep them in the live
            // view hierarchy during both idle and regeneration; fade instead of rasterizing.
            if supportsLayerEffects {
                content.regenDust(refresh?.running == true)
            } else {
                content
                    .opacity(refresh?.running == true ? 0.45 : 1)
                    .animation(.easeOut(duration: 0.25), value: refresh?.running == true)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.card, in: .rect(cornerRadius: 24, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 24, style: .continuous).stroke(Theme.border, lineWidth: 1))
        // While it is written — the first time or again with ↻ — the light runs round the card (owner 2026-11-24).
        .waitBeam(waiting || refresh?.running == true, cornerRadius: 24)
        .shadow(color: .black.opacity(0.04), radius: 8, y: 2)
    }
}

/// Chunk colors by grammatical role: noun blue, verb red, stative green, adverb gold.
enum ChunkKind: CaseIterable, Hashable {
    case noun, verb, stative, adverb, particle

    init(pos: String) {
        let p = pos.uppercased()
        if p.hasPrefix("ADV") || p == "D" { self = .adverb }
        // Japanese particles (を・に・が) and English prepositions / articles: the glue between the words. Mandarin's
        // 助詞 (Ptc: 的・了・嗎・把) and 接続詞 (Conj) too, and the old cards' role C (接続・介詞) as on the web
        // (`pos.ts`) — they fell through to 名詞 and 状態動詞 (owner 2026-10-22: 「品詞をより高い精度に」).
        else if ["P", "PART", "PREP", "DET", "ART", "PTC", "CONJ", "C"].contains(p)
                    || p.contains("助詞") || p.contains("前置") || p.contains("接続") { self = .particle }  // l10n-ignore (matching server POS)
        // Vst (喜歡・怕・需要・擔心: a stative verb that takes an object) is a verb, not an adjective — as the chunk
        // rules already read it (`ChunkRules.isPredicateStative`, check 2026-11-03 H5).
        else if p.hasPrefix("VST") { self = .verb }
        else if p.hasPrefix("VS") || p == "A" || p.hasPrefix("ADJ") || p.contains("形容") || p.contains("状態") { self = .stative }  // l10n-ignore (matching server POS)
        else if p.hasPrefix("V") || p == "AUX" || p.contains("動") { self = .verb }  // l10n-ignore (matching server POS)
        else { self = .noun }
    }

    /// The colours of 版25 (docs/word-detail-design.md §1), brighter on the dark appearance.
    var ink: Color {
        switch self {
        case .noun: Color(light: 0x0083FF, dark: 0x4DA3FF)
        case .verb: Color(light: 0xFF3B30, dark: 0xFF6B63)  // vivid (owner 2026-10-23 evening), near iOS systemRed
        case .stative: Color(light: 0x2FA84F, dark: 0x4CD07D)
        case .adverb: Color(light: 0xA08A2E, dark: 0xD9B850)
        case .particle: Color(light: 0x7C8798, dark: 0x99A6B8)
        }
    }

    /// The everyday names (owner 2026-10-24: 「品詞の名前は一般的な呼び方」): 名詞・動詞・形容詞・副詞・前置詞.
    var label: String {
        switch self {
        case .noun: L("名詞")
        case .verb: L("動詞")
        case .stative: L("形容詞")
        case .adverb: L("副詞")
        case .particle: L("前置詞")
        }
    }

    func label(for target: String) -> String { label }
}

/// A section being written by the server: the card's frame with a soft moving sheen.
struct SectionSkeleton: View {
    let title: String
    let icon: String
    @State private var phase: CGFloat = -1
    @Environment(\.appReduceMotion) private var reduceMotion

    var body: some View {
        SectionCard(title: title, icon: icon, waiting: true) {
            VStack(alignment: .leading, spacing: 10) {
                ForEach([0.92, 0.7, 0.8], id: \.self) { w in
                    RoundedRectangle(cornerRadius: 6).fill(Theme.secondary)
                        .frame(height: 14)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .scaleEffect(x: w, y: 1, anchor: .leading)
                }
            }
            .overlay {
                GeometryReader { g in
                    LinearGradient(colors: [.clear, .white.opacity(0.75), .clear], startPoint: .leading, endPoint: .trailing)
                        .frame(width: g.size.width * 0.45)
                        .offset(x: phase * g.size.width * 1.4)
                }
                .mask(VStack(alignment: .leading, spacing: 10) {
                    ForEach(0..<3, id: \.self) { _ in RoundedRectangle(cornerRadius: 6).frame(height: 14) }
                })
                .allowsHitTesting(false)
            }
        }
        .accessibilityLabel(L("\(title)を作っています"))
        .task {
            guard !reduceMotion else { return }
            while !Task.isCancelled {
                phase = -1
                withAnimation(.easeInOut(duration: 1.2)) { phase = 1 }
                try? await Task.sleep(for: .seconds(1.5))
            }
        }
    }
}

/// What the word page works out from the word's card (`WordDetailView.derived`), with what it was worked out from.
struct DerivedContent {
    struct Key: Equatable {
        let word: Word?
        let reader: String
        let chunksShown: Bool
    }
    let key: Key
    let learningLang: String
    var chunks: [UsageChunk]
    var shownExamples: [(item: ExampleItem, hit: ChunkRules.ExampleHit?)]
}

/// Holds `DerivedContent` across the page's draws (a class: filling it while the page is drawn changes nothing on screen).
final class DerivedMemo {
    var content: DerivedContent?
}
