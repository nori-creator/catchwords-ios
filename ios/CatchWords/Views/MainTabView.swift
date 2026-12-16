import SwiftUI
import StoreKit

enum AppTab: Int, CaseIterable, Identifiable {
    case home, dex, camera, review, settings

    var id: Int { rawValue }

    var title: String {
        switch self {
        case .home: L("ホーム")
        case .dex: L("図鑑")
        case .camera: L("カメラ")
        // 学習 for the developer while the learning mode is built (owner 2026-12-07: タブの「復習」を「学習」に — 「はい」).
        case .review: StudyFeature.enabled ? L("学習") : L("復習")
        case .settings: L("設定")
        }
    }

    var icon: String {
        switch self {
        case .home: "house"
        case .dex: "book"
        case .camera: "camera"
        case .review: StudyFeature.enabled ? "graduationcap" : "sparkles"
        case .settings: "gearshape"
        }
    }
}

/// The word a catch is about to land in the 図鑑 (`AppRouter.dexWarm`).
nonisolated struct DexWarm: Equatable, Sendable {
    var headword: String
    /// The candidate's category, for a word outside the catalog.
    var categoryKey: String?
    /// A re-encounter: the sticker of the word already in the dex (it lands on that word's own square).
    var ownedStickerId: String?
}

/// Shared navigation state so the reward flight can open the dex and target the new cell.
@Observable
final class AppRouter {
    var tab: AppTab = .home {
        // Leaving the camera ends 学習's 文字: the next camera is the camera again.
        didSet { if tab != .camera { textFromStudy = false } }
    }
    /// The screen's width, and the shift that puts a view centred in the safe area on the screen's middle — iPhone Duo's
    /// fold when it is open and held sideways (the clock's strip on one side made the bar, the shutter and the two pages
    /// sit off the fold: owner 2026-10-30 「下のカメラアイコンがおり目中心にくるようにして」「スマホの折り目で画面を半分にして」).
    /// 0 elsewhere.
    var screenWidth: CGFloat = 0
    var foldShift: CGFloat = 0
    /// The fold's x on the screen (sideways on the Duo), nil elsewhere.
    var foldX: CGFloat? { isOpenSideways ? screenWidth / 2 : nil }
    var isOpenSideways: Bool = false
    /// iPhone Duo folded (the outer screen) or open and held sideways: the window has a strip on one side (the clock's,
    /// the camera's) and the tab bar stands in it as a vertical rail, so every screen gets the whole height (owner
    /// 2026-10-31: 「折りたたんだ時も見開きの時も下のバー右端を縦の帯に配置…縦の全画面を使うようにして」; Apple's iPhone Duo
    /// guidance puts the tab bar, toolbars and the back button in that strip). nil: the bar at the bottom (iPhone, Duo
    /// open upright).
    var railEdge: HorizontalEdge?
    /// The strip's width (the window's safe-area inset on that side).
    var railStrip: CGFloat = 0
    var usesRail: Bool { railEdge != nil }
    /// The rail is never narrower than this: where the strip is narrower, the screens keep the rest free beside it.
    static let railWidth: CGFloat = 64
    /// How much wider the rail is than the strip it stands in (the screens leave that much free on its side).
    var railOverhang: CGFloat { usesRail ? max(0, Self.railWidth - railStrip) : 0 }
    /// The room a screen keeps at its bottom for the floating tab bar: `bar` with the bar at the bottom, `rail` (just the
    /// usual margin) when the bar is a rail at the side.
    func barRoom(_ bar: CGFloat, rail: CGFloat = 16) -> CGFloat { usesRail ? rail : bar }
    var landingStickerId: String?
    /// The catch's star waiting for the save: it leaves from the celebration's sticker (CaptureView → CatchLanding).
    var catchStar: CatchStar?
    /// A catch landing in progress: the dex opens in ギャラリー and the star flies into the slot (the 図鑑 side, never
    /// the shelf).
    var landing: CatchLandingController? {
        didSet { if landing != nil { dexBooks = false } }
    }
    /// The 図鑑 tab shows the wordbooks' shelf (its 図鑑｜単語帳 switch, owner 2026-11-28: 図鑑と単語帳は分ける).
    var dexBooks = false
    /// The 復習 tab shows the wordbooks' review (its own 図鑑｜単語帳 switch).
    var reviewBooks = false
    /// The developer's 学習 tab opens on the learning screen (`StudyHomeView`); its 学習｜図鑑｜単語帳 switch goes to the
    /// reviews as they were. Not used while `StudyFeature` is off (everyone else's tab is 復習 as before).
    var reviewStudy = true
    /// A wordbook the shelf opens when it shows (a page's words just added to it, `TextScanView`).
    var openBookId: String?
    /// The camera opens in 文字 mode (the empty shelf's 「文字で撮る」, 学習's 「頁を撮る」).
    var cameraTextMode = false
    /// Where the developer's 学習 tab stands (owner 2026-12-10: 「MTC のものはすべて、学習モードのところに固めてほしい」):
    /// its home, or the shelf and the wordbooks' review opened from it (the 図鑑 tab and the camera keep only their own).
    var studyRoom: StudyRoom = .home
    /// The camera was opened in 文字 from 学習: its 「‹ 学習」 goes back there.
    var textFromStudy = false
    /// 連続スキャン: the pages taken in 文字 mode and not added yet (kept here, so going to another tab and back keeps
    /// them and their reading goes on).
    let textScan = TextScanSession()
    /// A catch's GET moment is playing and its word is about to land: the 図鑑's page is built now, unseen under the
    /// camera screen, and put where the word will land (`MainTabView`'s pages, `DexView.warm`). Set by the GET moment
    /// once its headline has settled (`CatchCelebrationView.warmDex`); gone when the landing opens the 図鑑, when the GET
    /// moment is left without one, and on any other tab.
    var dexWarm: DexWarm?
    var detailSticker: Sticker?
    /// しらべる (the dictionary) is open over the tabs (the magnifier at the top of the home screen).
    var lookupOpen: Bool = false
    /// The later photo (`encounters` id) the word page opens on, when it was opened from that photo (check 2026-11-03 H7).
    var detailEncounterId: String?
    var showPaywall: Bool = false
    /// Today's free catches (`CatchLimitSheet`): opened when they run out, or from the camera's counter.
    var showCatchLimit: Bool = false

    /// No catch left today: the paywall once Pro is sold, until then the limit sheet (come back tomorrow).
    func showLimitReached() {
        if PlanStore.paywallEnabled { showPaywall = true } else { showCatchLimit = true }
    }
    /// Home's 「解析待ち」 banner: open the camera with its waiting list showing.
    var openPending: Bool = false
    /// True while the camera "machine" (live preview / selfie / analyzing) fills the screen.
    var cameraImmersive: Bool = true
    /// Analyzing and the reward stage take the whole screen (no tab bar). Set by the camera screen, and read only while
    /// the camera tab shows (`cameraFullScreen`): what it last set never hides the tab bar of another tab.
    var tabBarHidden: Bool = false
    /// The camera tab shows a catch full screen (analyzing, the words, the GET moment).
    var cameraFullScreen: Bool { tabBarHidden && tab == .camera }
    /// No tab bar while the camera shows a catch full screen or a catch lands in the dex (the page rises over everything;
    /// the bar slides back in once the word has landed). Shown, it is always on top (MainTabView). 2026-10-15 (UI tour,
    /// ja/en): after a typed word landed, the review and settings tabs could not be reached — the tab bar was still in
    /// the screen's tree but out of sight, and taps on it went to the dex page under it.
    var hidesTabBar: Bool { cameraFullScreen || landing != nil || praise != nil }
    /// A new word was saved (`CaptureView.finishSave`, not a re-encounter): the praise flow looks at it (`PraiseFlow`).
    var caughtNew: CaughtWord?
    /// The praise on screen (`PraiseCelebrationView`), over every tab (owner 2026-10-25).
    var praise: PraiseMoment?
    /// First-run tour over the real screens (FirstCatchFlow's experience steps).
    var tour: TourStep = .off
    /// The camera screen's camera faces the learner (切替): the tour's 撮る card then says to shoot themselves with the
    /// thing (owner 2026-11-07: 「自撮りモードで何を撮ればいいかわからない。物と一緒に撮ってみようというふうな解説文」).
    var cameraFront = false
    /// A photo has been taken and is being analysed: the 撮る card is not shown then.
    var photoInFlight = false
    /// The selfie step after the shutter: the 撮る card says to shoot themselves with the thing, without its スキップ
    /// and ‹ (owner 2026-11-08: the card's スキップ there left the catch and the photo was never saved — the selfie
    /// screen's own スキップ goes on with the catch; then 「自撮りの時のものと一緒に撮ってみようっていう案内が出なかった」
    /// when the card was hidden over the whole step).
    var selfieStep = false
    /// The guide's card is on screen (not yet gone away): the 撮る step's shutter waits for it (owner 2026-11-08: a learner
    /// pressed the shutter while the card covered the picture and took a picture they had not seen).
    var tourCardVisible = false
    /// The word caught during the tour (used by the Dex / word / review steps).
    var tourStickerId: String?
    /// `.wordSection`: the word page's section the guide is on, and the page's sections in order (the page tells).
    var tourSection: CardSection?
    var tourSections: [CardSection] = []
    /// The word sheet zooms out of the tile it was opened from (iOS 18 zoom transition). Set by MainTabView.
    var detailZoom: Namespace.ID?
    /// The open word came from a tile marked with `detailZoomSource` (Dex grid / list), so the sheet zooms.
    var detailZoomed: Bool = false
    /// The camera tab's icon is still flying into the shutter: the real shutter waits hidden until it lands.
    var shutterFlying: Bool = false
    /// A word page's 「いま復習する」: the review tab brings this sticker in as the next card, due or not (on its 図鑑 side).
    var reviewNow: String? {
        didSet { if reviewNow != nil { reviewBooks = false; reviewStudy = false } }
    }
    /// A one-line notice over every tab (a catch's background save reports a failure here: the camera
    /// screen, which has its own toast, is gone by then).
    var notice: String?
    @ObservationIgnored private var noticeToken = 0

    /// `seconds`: how long it stays (a notice of several lines needs longer to read).
    func showNotice(_ text: String, seconds: Double = 3.5) {
        noticeToken += 1
        let token = noticeToken
        withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) { notice = text }
        Task {
            try? await Task.sleep(for: .seconds(seconds))
            guard noticeToken == token else { return }
            withAnimation(.easeOut(duration: 0.25)) { notice = nil }
        }
    }

    /// Open a word's sheet; `zoom` only when the tapped tile carries `detailZoomSource(_:)`. A catch still being
    /// saved opens at once too (owner 2026-10-11: 「キャッチしたてのときその単語の詳細に進めない」): its page waits
    /// for the save by itself and turns into the saved word in place (WordDetailView, `DexStore.current`).
    func openDetail(_ sticker: Sticker, zoom: Bool) {
        detailZoomed = zoom && detailZoom != nil
        detailSticker = sticker
    }

    func advanceTour(from step: TourStep, to next: TourStep) {
        guard tour == step else { return }
        withAnimation(.spring(response: 0.4, dampingFraction: 0.88)) { tour = next }
    }

    /// After the forgetting curve (2026-11-07: the review comes before the word page): the dex, with the word just
    /// caught lit to open — its page is the guide's last part.
    func tourToWord() {
        withAnimation(.spring(response: 0.4, dampingFraction: 0.88)) {
            tab = .dex
            tour = .dexOpen
        }
    }

    /// The tour is over: back on the home screen, where its end is celebrated (`TourCompleteView`).
    func tourFinish() {
        withAnimation(.spring(response: 0.45, dampingFraction: 0.9)) {
            tour = .complete
            tab = .home
        }
    }
}

/// The tab bar, in a view of its own that watches the router itself (`AppRouter.hidesTabBar`). UI tour 2026-10-16
/// (zh-TW/en, after a typed word landed): the trace has "landing end … current=true" and then nothing — not the
/// "tabbar hidden=false" line the bar's owner wrote the moment the bar came back after every other landing — and the
/// bar never came back (the review and settings tabs were missing from the screen for the rest of the run). By all signs
/// the tab screen (MainTabView), which owned the bar, did not draw again when the landing ended. The bar no longer
/// depends on that screen redrawing: this view watches the router and redraws on its own, and a landing is ended after
/// at most `CatchLanding.longest` even if its animation never finishes.
struct TabBarSlot: View {
    let onSelect: (AppTab) -> Void
    /// A tap on the tab already shown (it closes a word's page drawn in the tab screen).
    var onReselect: (() -> Void)? = nil
    @Environment(AppRouter.self) private var router

    var body: some View {
        @Bindable var router = router
        Group {
            if let edge = router.railEdge {
                // iPhone Duo folded or open sideways: a vertical rail in the strip at the side (`AppRouter.railEdge`).
                ZStack {
                    if !router.hidesTabBar {
                        CapsuleTabBar(selection: $router.tab, onCamera: router.tab == .camera && router.cameraImmersive,
                                      onSelect: onSelect, onReselect: onReselect, vertical: true)
                            .transition(.move(edge: edge == .trailing ? .trailing : .leading).combined(with: .opacity))
                            .onAppear { UITestTrace.log("tabbar view in tab=\(router.tab) rail") }
                            .onDisappear { UITestTrace.log("tabbar view out tab=\(router.tab) rail") }
                    }
                }
                .frame(width: max(router.railStrip, AppRouter.railWidth))
                .padding(.bottom, 14)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: edge == .trailing ? .bottomTrailing : .bottomLeading)
                .ignoresSafeArea(.container, edges: .horizontal)
            } else {
                ZStack(alignment: .bottom) {
                    if !router.hidesTabBar {
                        CapsuleTabBar(selection: $router.tab, onCamera: router.tab == .camera && router.cameraImmersive,
                                      onSelect: onSelect)
                            .padding(.bottom, 4)
                            .offset(x: router.foldShift)
                            .transition(.move(edge: .bottom).combined(with: .opacity))
                            .onAppear { UITestTrace.log("tabbar view in tab=\(router.tab)") }
                            .onDisappear { UITestTrace.log("tabbar view out tab=\(router.tab)") }
                    }
                }
            }
        }
        .animation(.spring(response: 0.4, dampingFraction: 0.9), value: router.hidesTabBar)
        .onChange(of: router.hidesTabBar) { _, hidden in UITestTrace.log("tabbar hidden=\(hidden) tab=\(router.tab)") }
    }
}

struct MainTabView: View {
    @State private var router = AppRouter()
    @Environment(DexStore.self) private var dex
    /// This account's "first tour still to run" (`TourStep.pendingStorageKey`, kept per account).
    @AppStorage private var tourPending: Bool
    @Environment(\.appReduceMotion) private var reduceMotion
    @Namespace private var detailZoom
    @State private var flightToken = 0
    /// iPhone Duo open and held sideways: the word's page covers the whole screen (`wordPage`).
    @State private var wideScreen = false
    @Environment(ProfileStore.self) private var profile
    /// The system's App Store rating sheet (App Review Guideline 5.6.1: no custom review prompts).
    @Environment(\.requestReview) private var requestReview
    @Environment(\.displayScale) private var displayScale

    /// `-uiStoreSection` (DEBUG, StoreShot): the word page opens scrolled to this section.
    private var storeFocus: CardSection? {
        #if DEBUG
        return StoreShot.section.flatMap(CardSection.init(rawValue:))
        #else
        return nil
        #endif
    }

    init() {
        _tourPending = AppStorage(wrappedValue: false, TourStep.pendingStorageKey(for: SupabaseClient.shared.userId))
    }

    private func wordPage(_ sticker: Sticker) -> some View {
        WordDetailView(sticker: sticker, previewFocus: storeFocus)
            .environment(router)
            .modifier(DetailZoomTransition(id: sticker.id, namespace: router.detailZoomed ? router.detailZoom : nil))
            .presentationDragIndicator(.visible)
            .presentationBackground(Theme.background)
            .modifier(WordPageGuide(router: router, onNext: wordTourNext, onSkip: tourSkip, onEnd: endTour, onBack: tourBackAction))
    }

    /// iPhone Duo folded, or open and held sideways (the tabs are a rail in the side strip, `AppRouter.usesRail`): the
    /// word's page is drawn in the tab screen under the rail instead of presented over it, so the tabs stay at hand
    /// (owner 2026-11-01 「単語の詳細でも右端にアイコンバーが並ぶように」; a sheet or a cover hid the rail). It closes
    /// with its ✕ or with any tab.
    private func inlineWordPage(_ sticker: Sticker) -> some View {
        WordDetailView(sticker: sticker, onClose: { router.detailSticker = nil }, previewFocus: storeFocus)
            .id(sticker.id)
            .environment(router)
            .background(Theme.background.ignoresSafeArea())
            .modifier(WordPageGuide(router: router, onNext: wordTourNext, onSkip: tourSkip, onEnd: endTour, onBack: tourBackAction))
    }

    /// The word's page in the tab screen (`inlineWordPage`) rather than a sheet or a cover.
    private var wordPageInline: Bool { router.usesRail }

    /// The fold from the window itself (its full width and safe-area insets, whatever this view ignores).
    private func measureFold() {
        guard let window = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene })
            .flatMap(\.windows).first(where: \.isKeyWindow) else { return }
        let size = window.bounds.size, insets = window.safeAreaInsets
        let open = size.width >= 800 && size.width > size.height
        router.screenWidth = size.width
        router.isOpenSideways = open
        // Positive when the clock's strip is on the right: the safe area's middle lies left of the fold, so it moves right.
        router.foldShift = open ? (insets.right - insets.left) / 2 : 0
        // A strip on one side (the outer screen's, or the inner screen's held sideways): the bar becomes a rail there.
        // The iPhone and the Duo open upright have none (their clock is at the top).
        let side = max(insets.left, insets.right)
        let edge: HorizontalEdge? = side >= 20 ? (insets.right >= insets.left ? .trailing : .leading) : nil
        if router.railEdge != edge || abs(router.railStrip - side) > 0.5 {
            router.railEdge = edge
            router.railStrip = edge == nil ? 0 : side
        }
    }

    private func wordPageDismissed() {
        router.detailZoomed = false
        // 単語の頁は案内の最後（2026-11-07: 復習の後。撮った語のチャンク・例文が届く時間を稼ぐ）: 見終えたら完了。
        if router.tour.isWord { router.tourFinish() }
    }

    var body: some View {
        ZStack(alignment: .bottom) {
            Group {
                // The 図鑑's page stands beside the other tabs' pages rather than among them, so that the page a catch's GET
                // moment builds ahead (`AppRouter.dexWarm`: unseen, under the camera screen) is the very page that
                // rises when the word lands. Built at the landing, it stalled the frames in which the GET screen
                // faded and the page rose (owner 2026-11-25: 「タップした後の図鑑のアニメーションカクカクしてる…止まらない
                // ようにして」).
                if router.tab == .dex || router.dexWarm != nil {
                    let onTab = router.tab == .dex
                    // The 単語帳 side (図鑑｜単語帳): the shelf over the dex, which stays built under it. A catch landing,
                    // the GET moment's page built ahead and the first-run tour always show the 図鑑 side.
                    let books = onTab && router.dexBooks && !StudyFeature.enabled && router.landing == nil && router.dexWarm == nil && router.tour == .off
                    let shown = onTab && !books
                    DexView(startInGallery: router.landing != nil || router.landingStickerId != nil || router.dexWarm != nil,
                            warming: !onTab && router.landing == nil)
                        // Built ahead: there, not seen, not touched, not read out. A catch landing: the page rises over
                        // the camera screen (film v6: 140 px with a fade, .4 s) — these two when it was built ahead, the
                        // transition below when it is built now.
                        .opacity(shown ? 1 : 0)
                        .offset(y: shown || onTab ? 0 : 52)
                        .allowsHitTesting(shown)
                        .accessibilityHidden(!shown)
                        .transition(router.landing != nil
                                    ? AnyTransition.asymmetric(insertion: AnyTransition.offset(y: 52).combined(with: .opacity),
                                                               removal: .opacity)
                                    : AnyTransition.opacity)
                        .zIndex(router.landing != nil ? 1 : 0)
                }
                if router.tab == .dex && router.dexBooks && !StudyFeature.enabled && router.landing == nil && router.dexWarm == nil && router.tour == .off {
                    BookShelfView()
                        .transition(.opacity)
                        .zIndex(2)
                }
                switch router.tab {
                case .home: HomeView().environment(\.colorScheme, .light).statusBarTone(.dark)  // the paper album stays paper
                case .dex: EmptyView()   // its page is above
                case .camera:
                    // Without the AI consent the camera stays off: its photos would go to AI (AIConsentGateView).
                    Group {
                        if AIConsent.shared.isGranted { CaptureView() } else { AIConsentGateView() }
                    }
                        // It stays under the rising page until the page covers it (.4 s), and is gone before the
                        // camera is put back (`CaptureView.addToDex` resets it .7 s after the tap: still here then, the
                        // whole camera screen was built again under the page, in the middle of the landing).
                        .transition(router.landing != nil
                                    ? AnyTransition.asymmetric(insertion: .opacity,
                                                               removal: AnyTransition.opacity.animation(.linear(duration: 0.01).delay(0.45)))
                                    : AnyTransition.opacity)
                case .review:
                    if StudyFeature.enabled && router.reviewStudy && router.tour == .off {
                        StudyRoomView().transition(.opacity)
                    } else if router.reviewBooks && router.tour == .off {
                        BookReviewHome().transition(.opacity)
                    } else {
                        ReviewView()
                    }
                case .settings: SettingsView()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            // The rail is wider than the strip it stands in: the screens keep that much free beside it.
            .safeAreaPadding(router.railEdge == .leading ? .leading : .trailing, router.railOverhang)

            if wordPageInline, let sticker = router.detailSticker {
                inlineWordPage(sticker)
                    .safeAreaPadding(router.railEdge == .leading ? .leading : .trailing, router.railOverhang)
                    .transition(.move(edge: .bottom))
                    .zIndex(1.5)
            }

            // Above every tab's page, the dex rising for a landing too (it takes zIndex 1 for that).
            TabBarSlot(onSelect: { tab in
                if wordPageInline { router.detailSticker = nil }
                beginShutterFlight(tab)
            }, onReselect: { if wordPageInline { router.detailSticker = nil } })
                .zIndex(2)
        }
        .overlay {
            if let landing = router.landing { CatchLandingOverlay(controller: landing) }
        }
        .overlay {
            if let moment = router.praise {
                PraiseCelebrationView(moment: moment) {
                    withAnimation(.easeOut(duration: 0.3)) { router.praise = nil }
                }
                .transition(.opacity)
            }
        }
        .onChange(of: router.caughtNew) { _, caught in
            guard let caught else { return }
            let start = profile.createdAt
            Task { await PraiseFlow.afterCatch(caught, router: router, dex: dex, start: start, requestReview: requestReview) }
        }
        .overlay(alignment: .top) {
            if let notice = router.notice {
                // The camera's toast, over every tab.
                Text(notice)
                    .scaledFont(size: 14, weight: .medium)
                    .foregroundStyle(.white)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                    // Several lines (a failed save says what happened and that the word was kept): a rounded card.
                    .background(Theme.toastInk.opacity(0.88),
                                in: RoundedRectangle(cornerRadius: notice.contains("\n") ? 18 : 30, style: .continuous))
                    .padding(.top, 60)
                    .padding(.horizontal, 24)
                    .transition(.move(edge: .top).combined(with: .opacity))
                    .allowsHitTesting(false)
                    .ignoresSafeArea()
            }
        }
        .overlayPreferenceValue(TourAnchorKey.self) { anchors in
            let _ = UITestTrace.tick("MainTab.tourAnchors")
            // The catch hides the tab bar for its whole flow; its capture steps still need the guide. Never over a
            // word landing in the dex: the card waits until the word has landed (it used to darken the landing).
            if router.tour != .off, !router.tour.isWord, !router.tour.isSilent, router.tour != .complete, router.landing == nil,
               !(router.tour == .shoot && router.photoInFlight),
               !router.cameraFullScreen || (router.tab == .camera && router.tour.isCapture) {
                let selfieShot = router.tour == .shoot && router.selfieStep
                TourLayer(step: router.tour, anchors: anchors, onNext: tourNext, onSkip: tourSkip, onEnd: endTour,
                          onBack: selfieShot ? nil : tourBackAction,
                          selfie: router.tour == .shoot && (router.cameraFront || router.selfieStep),
                          hidesSkip: selfieShot,
                          onCardShown: { router.tourCardVisible = $0 },
                          bottomClearance: router.barRoom(84, rail: 12))
                    .transition(.opacity)
            }
        }
        .overlayPreferenceValue(TourAnchorKey.self) { anchors in
            // The camera tab's icon tossed into the shutter (both places already publish tour anchors).
            GeometryReader { geo in
                if router.shutterFlying, router.tab == .camera,
                   let tab = anchors[.cameraTab], let shutter = anchors[.shutter] {
                    let from = geo[tab]
                    let to = geo[shutter]
                    ShutterFlight(from: CGPoint(x: from.midX, y: from.midY),   // the raised disc itself
                                  to: CGPoint(x: to.midX, y: to.midY)) {
                        Haptics.impact(.light, intensity: 0.8)
                        router.shutterFlying = false
                    }
                    .id(flightToken)
                }
            }
            .allowsHitTesting(false)
        }
        .overlay {
            if router.tour == .complete {
                // The catch's picture; the sample word's when the catch is gone (never the bare logo while a word exists).
                // Owner 2026-11-08: the picture the learner took, wherever there is one — the guide's catch, else their
                // newest own word — and the sample only when they have none.
                TourCompleteView(sticker: router.tourStickerId.flatMap { dex.sticker(id: $0) }
                                    ?? dex.stickers.filter { !$0.isSample }.max { $0.takenAt < $1.takenAt }
                                    ?? dex.stickers.first { $0.isSample },
                                 onDone: { endTour() }, onAgain: { restartTour() })
                    .transition(.opacity.combined(with: .scale(scale: 1.02)))
                    .zIndex(3)
            }
        }
        .environment(router)
        // The word's page: a sheet on the iPhone; with iPhone Duo open and held sideways, the whole screen (its two pages
        // side by side — owner 2026-10-30: 「単語の詳細を開いたときにページの中央部分しか使ってないのがもったいない」; a sheet
        // stayed a narrow card in the middle there whatever its sizing).
        .sheet(item: wideScreen || wordPageInline ? Binding<Sticker?>.constant(nil) : $router.detailSticker,
               onDismiss: wordPageDismissed) { sticker in
            wordPage(sticker)
        }
        .fullScreenCover(item: wideScreen && !wordPageInline ? $router.detailSticker : Binding<Sticker?>.constant(nil),
                         onDismiss: wordPageDismissed) { sticker in
            wordPage(sticker)
        }
        // しらべる: over every tab. A word opened from it (one of the learner's own, or one just added) closes it first,
        // then its page opens as from the dex.
        .fullScreenCover(isPresented: Binding(get: { router.lookupOpen }, set: { router.lookupOpen = $0 })) {
            LookupSearchView { sticker in
                router.lookupOpen = false
                Task { @MainActor in
                    try? await Task.sleep(for: .milliseconds(450))
                    router.detailSticker = dex.current(sticker.id) ?? sticker
                }
            }
            .environment(dex)
            .environment(router)
        }
        .animation(.spring(response: 0.42, dampingFraction: 0.9), value: wordPageInline ? router.detailSticker?.id : nil)
        .onGeometryChange(for: Bool.self) { $0.size.width >= 800 && $0.size.width > $0.size.height } action: { wideScreen = $0 }
        .onGeometryChange(for: CGSize.self) { $0.size } action: { _ in measureFold() }
        // Turned straight from one sideways hold to the other, the size stays and the clock's strip changes side: the
        // safe area tells (the rail and the fold's offset follow the strip).
        .onGeometryChange(for: EdgeInsets.self) { $0.safeAreaInsets } action: { _ in measureFold() }
        .onAppear {
            router.detailZoom = detailZoom
            AppEvents.screen(AppEvents.Screen(router.tab))
            beginTourIfPending()
            openNotification(NotificationRouter.shared.pending)
        }
        // Every caught word's 図鑑 name drawn ahead as soon as the dex is read, off the main thread (`DexNameArt`): the
        // 図鑑's page built during a catch's GET moment (`AppRouter.dexWarm`) then only shows pictures. Drawn when the
        // 図鑑 first opened, a page built before that typeset every name with its reading three ways (owner 2026-11-27:
        // 「カメラ撮ってから、図鑑に追加されるまでの全てのアニメーション　限界まで滑らかにして」).
        .task(id: dex.hasLoaded ? dex.stickers.count : -1) {
            guard dex.hasLoaded, CCZhuyinWord.isMandarin else { return }
            let pinyin = UserDefaults.standard.string(forKey: "reading.pref") == "pinyin"
            let scale = displayScale
            let keys = dex.stickers.compactMap { s -> DexNameArt.Key? in
                guard let w = s.word, !w.headword.isEmpty else { return nil }
                return DexNameArt.Key(headword: w.headword, zhuyin: w.readingZhuyin ?? "", pinyin: w.pinyin ?? "",
                                      pinyinFirst: pinyin, size: 13, scale: scale)
            }
            await Task.detached(priority: .utility) { DexNameArt.warm(keys) }.value
        }
        #if DEBUG
        .task { await openStoreShot() }
        // CI's measured catch (`AutoCatch`): the AI consent given, then the camera tab, after the home screen settled.
        .task {
            guard AutoCatch.isOn else { return }
            for _ in 0..<120 where !AIConsent.shared.isLoaded { try? await Task.sleep(for: .milliseconds(250)) }
            if !AIConsent.shared.isGranted { AIConsent.shared.grant() }
            for _ in 0..<60 where !dex.hasLoaded { try? await Task.sleep(for: .milliseconds(250)) }
            try? await Task.sleep(for: .seconds(3))
            router.tab = .camera
        }
        // CI's 連続スキャン (`AutoScan`): the AI consent given, then the camera in 文字.
        .task {
            guard AutoScan.isOn else { return }
            for _ in 0..<120 where !AIConsent.shared.isLoaded { try? await Task.sleep(for: .milliseconds(250)) }
            if !AIConsent.shared.isGranted { AIConsent.shared.grant() }
            for _ in 0..<60 where !dex.hasLoaded { try? await Task.sleep(for: .milliseconds(250)) }
            // The demo's pages ready and the scan's sounds read before the camera opens (`DemoScan.prepare`).
            DemoScan.prepare()
            await SoundService.shared.prepareScanSounds()
            try? await Task.sleep(for: .seconds(2))
            UITestTrace.log("autoscan camera")
            router.cameraTextMode = true
            router.tab = .camera
        }
        // … and after each landing, back to the camera for the next round.
        .onChange(of: router.landing == nil) { _, done in
            guard AutoCatch.isOn, done, AutoCatch.round < AutoCatch.rounds else { return }
            Task {
                try? await Task.sleep(for: .seconds(3))
                router.tab = .camera
            }
        }
        // UI test (`WordOpenTests.test_catchLimitSheet`): the day's-limit sheet opened as the shutter opens it.
        .task {
            guard UserDefaults.standard.bool(forKey: "uiCatchLimitSheet") else { return }
            // After the AI consent (shown over this screen first), as on a phone.
            for _ in 0..<120 where !AIConsent.shared.isGranted { try? await Task.sleep(for: .milliseconds(500)) }
            try? await Task.sleep(for: .seconds(2))
            router.showLimitReached()
        }
        #endif
        .onChange(of: NotificationRouter.shared.pending) { _, route in openNotification(route) }
        // A word's reminder or widget tapped at launch waits for the dex to know that word.
        .onChange(of: dex.hasLoaded) { _, loaded in if loaded { openNotification(NotificationRouter.shared.pending) } }
        .onChange(of: tourPending) { _, _ in beginTourIfPending() }
        // The guide waits for the AI consent (RootView shows it over this screen right after onboarding): started
        // under it, the first card's 4 seconds ran out behind the consent (check A2), and without the consent the
        // camera tab is the gate screen, where the guide could not go on (A3). 「同意する」 later (the consent screen or
        // 設定) starts the waiting guide.
        .onChange(of: AIConsent.shared.isGranted) { _, granted in if granted { beginTourIfPending() } }
        // The guide is over once its end is on screen: a relaunch before 「はじめる」 must not start it again (A7).
        .onChange(of: router.tour) { _, step in
            if step == .complete { tourPending = false }
            AppEvents.tourStep(step.rawValue)
        }
        .onChange(of: router.tab) { _, tab in
            AppEvents.screen(AppEvents.Screen(tab))
            if tab == .camera { router.advanceTour(from: .tapCamera, to: .shoot) }
            if tab == .dex { router.advanceTour(from: .dexTab, to: .dexCover) }
            // The camera screen's full-screen catch is over once another tab shows: coming back to the camera starts
            // from its own setting (`CaptureView.syncChrome` on appear), never from one it left behind.
            if tab != .camera { router.tabBarHidden = false }
            // A page built ahead for a catch (`dexWarm`) belongs to the camera's GET moment only.
            if tab != .camera, router.dexWarm != nil { router.dexWarm = nil }
        }
        .onChange(of: router.detailSticker) { old, s in
            if s != nil, router.tour == .dexOpen {
                router.tourSection = nil   // the page lights its first section once it knows them
                router.advanceTour(from: .dexOpen, to: .wordSection)
            }
            if old == nil, s != nil { UITestTrace.log("word page asked") }
            if old == nil, s != nil { AppEvents.screen(.word) }
            if old != nil, s == nil { AppEvents.screen(AppEvents.Screen(router.tab)) }
            // Every way into a word (dex, home, review, a reminder) pons open; closing it pons back.
            if old == nil, s != nil { SoundService.shared.pon(open: true) }
            if old != nil, s == nil { SoundService.shared.pon(open: false) }
            // Drawn in the tab screen, the page has no presentation to call back when it closes.
            if wordPageInline, old != nil, s == nil { wordPageDismissed() }
        }
        .fullScreenCover(isPresented: $router.showPaywall) {
            PaywallView()
                .statusBarTone(.automatic)
        }
        .sheet(isPresented: $router.showCatchLimit) {
            CatchLimitSheet()
                // The sheet is presented from outside `.environment(router)` above, so it gets the router here: without
                // it the sheet's `@Environment(AppRouter.self)` stopped the app the moment the day's last free catch was
                // used and the shutter was pressed again (TestFlight 1.0.5 (1089), 2026-11-08 21:07).
                .environment(router)
                // Half the screen held it on most iPhones; on a small one (SE) or with large text the ad's button was
                // cut off (check 2026-11-03 B6): it can be pulled up to the whole screen.
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
        }
    }

    /// A tap on the camera tab: its icon flies into the shutter (skipped with Reduce Motion).
    private func beginShutterFlight(_ tab: AppTab) {
        guard tab == .camera, !reduceMotion else { return }
        flightToken += 1
        let token = flightToken
        router.shutterFlying = true
        // Safety net: the shutter must never stay hidden if the flight could not start.
        Task {
            try? await Task.sleep(for: .milliseconds(1200))
            if flightToken == token { router.shutterFlying = false }
        }
    }

    /// A tapped reminder: the review tab (a picture quiz: with its word's question first), or a widget's word.
    private func openNotification(_ route: NotificationRoute?) {
        guard let route else { return }
        // Cold launch: the dex isn't read yet, so the word can't be found — keep the route until it is.
        if case .sticker(_) = route, !dex.hasLoaded { return }
        if case .quiz(_) = route, !dex.hasLoaded { return }
        NotificationRouter.shared.pending = nil
        switch route {
        case .review:
            // A review reminder is about the words due: the review as it was, not the 学習 screen.
            router.detailSticker = nil
            router.reviewStudy = false
            router.tab = .review
        case .home:
            router.detailSticker = nil
            router.tab = .home
        case .sticker(let id):
            if let s = dex.sticker(id: id) {
                router.tab = .dex
                router.detailSticker = s
            } else {
                router.reviewStudy = false
                router.tab = .review
            }
        case .quiz(let id):
            // The word the picture asked about comes first (ReviewView `applyReviewNow`, as 「いま復習する」);
            // a word deleted since: the round as it is.
            router.detailSticker = nil
            router.reviewStudy = false
            router.tab = .review
            if dex.sticker(id: id) != nil { router.reviewNow = id }
        case .pendingPhotos:
            // Like the home banner: the camera opens its 「解析待ち」 list.
            router.detailSticker = nil
            router.openPending = true
            router.tab = .camera
        }
    }

    private func beginTourIfPending() {
        guard tourPending, router.tour == .off, AIConsent.shared.isGranted else { return }
        router.tab = .home
        // Straight to the first thing to do (the camera); the home's own explanation step is gone (2026-10-27).
        withAnimation(.easeOut(duration: 0.3)) { router.tour = .tapCamera }
    }

    private func tourNext() {
        switch router.tour {
        case .detail: router.advanceTour(from: .detail, to: .peel)
        case .homeAdded: router.advanceTour(from: .homeAdded, to: .dexTab)
        case .dexCover: router.advanceTour(from: .dexCover, to: .dexMap)
        case .dexMap: router.advanceTour(from: .dexMap, to: .dexGrid)
        case .dexGrid: router.advanceTour(from: .dexGrid, to: .dexShadow)
        case .dexShadow: startTourReview()   // the review before the word page (2026-11-07)
        case .memoryCurve: startTourWord()
        default: break
        }
    }

    /// After the forgetting curve: the dex, with the word just caught lit to open (its page is the guide's last part).
    /// No word of its own in the dex (the catch was skipped): the guide ends.
    private func startTourWord() {
        guard router.tourStickerId.flatMap({ dex.sticker(id: $0) }) != nil else {
            router.tourFinish()
            return
        }
        router.tourToWord()
    }

    /// 「チュートリアルをもう一度」 on the completion screen: the guide starts over from the camera, as a new catch.
    private func restartTour() {
        router.tourStickerId = nil
        router.tourSection = nil
        router.tourSections = []
        router.tab = .home
        withAnimation(.easeOut(duration: 0.3)) { router.tour = .tapCamera }
    }

    /// The steps over the word's page: its sections one by one, then the settings button, then (closing it) the review.
    private func wordTourNext() {
        switch router.tour {
        case .wordSection:
            let all = router.tourSections
            if let at = router.tourSection.flatMap({ all.firstIndex(of: $0) }), at + 1 < all.count {
                withAnimation(.spring(response: 0.4, dampingFraction: 0.88)) { router.tourSection = all[at + 1] }
            } else if router.tourSection == nil, let first = all.first {
                withAnimation(.spring(response: 0.4, dampingFraction: 0.88)) { router.tourSection = first }
            } else {
                router.advanceTour(from: .wordSection, to: .wordSettings)
            }
        case .wordSettings: router.detailSticker = nil   // its onDismiss starts the review
        default: break
        }
    }

    /// 「スキップ」: this step is left out and the guide goes on (owner 2026-11-07 — it used to end the guide). A step
    /// the learner acts on is skipped to the next place that needs no result of it: the 撮る steps to the dex (nothing
    /// was caught), the dex's buttons one by one, a quiz to the forgetting curve, the word page to the end.
    private func tourSkip() {
        Haptics.impact(.light)
        switch router.tour {
        case .tapCamera, .shoot, .pick, .choose, .detail, .peel, .homeAdded:
            withAnimation(.spring(response: 0.4, dampingFraction: 0.88)) {
                router.tab = .home
                router.tour = .dexTab
            }
        case .dexTab:
            withAnimation(.spring(response: 0.4, dampingFraction: 0.88)) {
                router.tab = .dex
                router.tour = .dexCover
            }
        case .dexCover: router.advanceTour(from: .dexCover, to: .dexMap)
        case .dexMap: router.advanceTour(from: .dexMap, to: .dexGrid)
        case .dexGrid: router.advanceTour(from: .dexGrid, to: .dexShadow)
        case .dexShadow: startTourReview()
        case .reviewPick, .reviewNext:
            withAnimation(.spring(response: 0.4, dampingFraction: 0.88)) { router.tour = .memoryCurve }
        case .memoryCurve: startTourWord()
        case .dexOpen: router.tourFinish()
        case .wordSection: router.advanceTour(from: .wordSection, to: .wordSettings)
        case .wordSettings: router.detailSticker = nil   // its onDismiss ends the guide
        case .off, .complete: break
        }
    }

    /// 「戻る」 (owner 2026-11-07 「チュートリアル　戻るボタンも追加して」): the step before, where there is one to go back to.
    /// nil, and no button, on the first step and in the catch itself (選ぶ・GET・図鑑に追加 have 撮り直す of their own, and
    /// 「図鑑に追加されました」 has nothing before it to redo).
    private var tourBackAction: (() -> Void)? {
        switch router.tour {
        case .off, .complete, .tapCamera, .pick, .choose, .detail, .peel, .homeAdded: return nil
        default: return { tourBack() }
        }
    }

    private func tourBack() {
        let spring = Animation.spring(response: 0.4, dampingFraction: 0.88)
        switch router.tour {
        case .shoot:
            withAnimation(spring) {
                router.tab = .home
                router.tour = .tapCamera
            }
        case .dexTab:
            // 「図鑑に追加されました」 only when something was caught; after a skipped catch, the camera's step.
            withAnimation(spring) { router.tour = router.tourStickerId != nil ? .homeAdded : .tapCamera }
        case .dexCover:
            withAnimation(spring) {
                router.tab = .home
                router.tour = .dexTab
            }
        case .dexMap: router.advanceTour(from: .dexMap, to: .dexCover)
        case .dexGrid: router.advanceTour(from: .dexGrid, to: .dexMap)      // DexView shows the map again
        case .dexShadow: router.advanceTour(from: .dexShadow, to: .dexGrid)
        case .reviewPick:
            withAnimation(spring) {
                router.tab = .dex
                router.tour = .dexShadow
            }
        case .reviewNext, .memoryCurve:
            // The quiz is asked again (ReviewView clears the answer and closes the curve).
            withAnimation(spring) { router.tour = .reviewPick }
        case .dexOpen:
            withAnimation(spring) {
                router.tab = .review
                router.tour = .memoryCurve   // ReviewView opens the curve on appearing
            }
        case .wordSection:
            let all = router.tourSections
            if let at = router.tourSection.flatMap({ all.firstIndex(of: $0) }), at > 0 {
                withAnimation(spring) { router.tourSection = all[at - 1] }
            } else {
                // Before the first section: the page closes and the dex lights the word again. The step changes first,
                // so closing the page is not taken as the end of the guide (`wordPageDismissed`).
                router.tour = .dexOpen
                router.detailSticker = nil
            }
        case .wordSettings:
            withAnimation(spring) {
                router.tourSection = router.tourSections.last
                router.tour = .wordSection
            }
        case .off, .complete, .tapCamera, .pick, .choose, .detail, .peel, .homeAdded: break
        }
    }

    private func startTourReview() {
        // Nothing to quiz on (no word in the dex): skip the practice instead of stopping on an empty review.
        guard dex.stickers.contains(where: { $0.word != nil }) else {
            router.tourFinish()
            return
        }
        withAnimation(.spring(response: 0.4, dampingFraction: 0.88)) {
            router.tour = .reviewPick
            router.tab = .review
        }
    }

    private func endTour() {
        // Ended before its last screen (「終了」): counted for the developer's 分析 (`AppEvents`).
        if router.tour != .off, router.tour != .complete { AppEvents.tourEnded() }
        tourPending = false
        router.detailSticker = nil
        router.tourSection = nil
        withAnimation(.spring(response: 0.45, dampingFraction: 0.9)) {
            router.tour = .off
            router.tab = .home
        }
    }
}

/// TabBar.tsx: floating capsule (87.6% width, ~55pt, full-capsule corners), a bubble exactly one
/// cell wide that slides between cells.
/// It stays the same white strip on the camera too (owner request 2026-10-02: no dark glass there),
/// only fully opaque so the dark machine behind it does not grey it.
///
/// The camera is the raised blue disc (B) for everyone (owner 2026-10-25: 「開発者の試しの下のバーのカメラを浮いた丸に
/// 変更して」). It was a developer's trial from 2026-10-16 (docs/backlog.md); the flat blue icon in the row is gone.
struct CapsuleTabBar: View {
    @Binding var selection: AppTab
    var onCamera: Bool
    /// Called with the tapped tab just before the selection changes (MainTabView starts the shutter flight).
    var onSelect: ((AppTab) -> Void)? = nil
    var onReselect: (() -> Void)? = nil
    /// iPhone Duo folded or open sideways: a rail standing in the strip at the side — the four tabs in a tall capsule,
    /// the camera disc under them where the thumb rests (Apple's iPhone Duo guidance: the tab bar stays bottom aligned).
    var vertical: Bool = false

    @Namespace private var bubble
    /// Taps per tab: drives each icon's bounce, so only the tab just chosen bounces.
    @State private var bounces: [AppTab: Int] = [:]

    /// The bar's height; the camera disc rises `raise` points above its top edge.
    static let height: CGFloat = 58
    static let raise: CGFloat = 16

    /// The rail's capsule width and each tab's height in it.
    static let railBarWidth: CGFloat = 56
    static let railCellHeight: CGFloat = 60

    var body: some View {
        if vertical { railBody } else { barBody }
    }

    private var railBody: some View {
        VStack(spacing: 14) {
            VStack(spacing: 0) {
                ForEach(AppTab.allCases.filter { $0 != .camera }) { tab in
                    cell(tab).frame(height: Self.railCellHeight)
                }
            }
            .padding(.vertical, 4)
            .frame(width: Self.railBarWidth)
            .background {
                Capsule().fill(Theme.card.opacity(onCamera ? 1 : 0.9)).background(.regularMaterial, in: Capsule())
                    .overlay { Capsule().stroke(Theme.border, lineWidth: 1) }
            }
            .shadow(color: .black.opacity(onCamera ? 0.3 : 0.1), radius: 14, y: 4)
            raisedCameraDisc
        }
        .animation(.easeInOut(duration: 0.25), value: onCamera)
    }

    private var barBody: some View {
        GeometryReader { geo in
            let width = min(geo.size.width * 0.92, 400)
            HStack(spacing: 0) {
                ForEach(AppTab.allCases) { tab in
                    if tab == .camera {
                        raisedCameraDisc
                    } else {
                        cell(tab)
                    }
                }
            }
            .frame(width: width, height: Self.height)
            .background {
                Capsule().fill(Theme.card.opacity(onCamera ? 1 : 0.9)).background(.regularMaterial, in: Capsule())
                    // The edge goes under the items, so the raised disc is never crossed by it.
                    .overlay { Capsule().stroke(Theme.border, lineWidth: 1) }
            }
            .shadow(color: .black.opacity(onCamera ? 0.3 : 0.1), radius: 16, y: 6)
            .frame(maxWidth: .infinity)
        }
        .frame(height: Self.height)
        .animation(.easeInOut(duration: 0.25), value: onCamera)
    }

    private func cell(_ tab: AppTab) -> some View {
        let isOn = selection == tab
        let tint = isOn ? Theme.primary : Theme.foreground.opacity(0.75)
        return Button { select(tab) } label: {
            VStack(spacing: 5) {
                Image(systemName: tab.icon)
                    .font(.system(size: 19, weight: .regular))
                    .frame(height: 21)
                    .foregroundStyle(tint)
                    .symbolEffect(.bounce, value: bounces[tab, default: 0])
                Text(tab.title).font(.system(size: 10, weight: .medium))
                    .lineLimit(1).minimumScaleFactor(0.7)
            }
            .foregroundStyle(tint)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background {
                if isOn {
                    Capsule()
                        .fill(Theme.primary.opacity(0.14))
                        .matchedGeometryEffect(id: "bubble", in: bubble)
                        .padding(4)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(PressableStyle(scale: 0.92))
        .tourAnchor(.dexTab, if: tab == .dex)
        .accessibilityLabel(tab.title)
        .accessibilityIdentifier("tab.\(String(describing: tab))")
    }

    /// The camera: a filled blue disc with the white camera, standing up over the bar's top edge with a soft shadow. It is
    /// drawn above the bar and still takes the tap there (nothing clips it); the bar's own height does not change, so the
    /// landing's hide / show and the safe area are as before. Not shown on the camera tab (it is the shutter there).
    private var raisedCameraDisc: some View {
        let isOn = selection == .camera
        let size: CGFloat = 56
        return Button { select(.camera) } label: {
            ZStack {
                Circle()
                    .fill(LinearGradient(colors: [Theme.primaryBright, Theme.primaryDeep], startPoint: .top, endPoint: .bottom))
                    .overlay(Circle().stroke(.white.opacity(0.9), lineWidth: 3))
                    .shadow(color: Theme.primary.opacity(0.45), radius: 12, y: 6)
                Image(systemName: "camera.fill")
                    .font(.system(size: size * 0.42, weight: .semibold))
                    .foregroundStyle(.white)
                    .symbolEffect(.bounce, value: bounces[.camera, default: 0])
            }
            .frame(width: size, height: size)
            // The guide lights the disc where it is drawn, raised above the bar (owner 2026-10-28: lit on the cell, the
            // ring sat below the disc).
            .tourAnchor(.cameraTab)
            .offset(y: vertical ? 0 : -Self.raise)
            .frame(maxWidth: vertical ? nil : .infinity, maxHeight: vertical ? nil : .infinity)
            // The whole cell takes the tap; the tap area moves up with the disc so its top is reachable.
            .contentShape(Rectangle().offset(y: vertical ? 0 : -Self.raise))
        }
        .buttonStyle(PressableStyle(scale: 0.92))
        // On the camera tab the disc has gone up into the camera screen's shutter (owner 2026-10-26: 「下のカメラアイコン
        // 押すと、うえに移るアニメーションとともにシャッターボタンになるように」), and comes back when another tab is
        // chosen. It goes at once — the flight (MainTabView, the same as before) carries it up from here.
        // Coming back (owner 2026-10-26: 「下のバーが戻るアニメーションもスムーズにして」): the middle opens first, then the
        // disc grows into it with the same soft spring as the bar, no overshoot past its neighbours.
        .opacity(isOn ? 0 : 1)
        .scaleEffect(isOn ? 0.6 : 1)
        .animation(isOn ? nil : .spring(response: 0.42, dampingFraction: 0.86).delay(0.08), value: isOn)
        // The other four tabs share the bar evenly meanwhile (owner 2026-10-26: 「4つのタブを均等に並べ直して」). The cell
        // narrows to nothing in the middle, so its centre — where the shutter flight starts — stays put.
        .frame(maxWidth: vertical ? nil : (isOn ? 0 : .infinity), maxHeight: vertical && isOn ? 0 : nil)
        .allowsHitTesting(!isOn)
        .accessibilityHidden(isOn)
        .accessibilityLabel(AppTab.camera.title)
        .accessibilityIdentifier("tab.camera")
    }

    private func select(_ tab: AppTab) {
        guard selection != tab else { onReselect?(); return }
        SoundService.shared.pon(open: true)   // a tab switch is a page opening: bubble pon + soft tap
        bounces[tab, default: 0] += 1
        onSelect?(tab)
        // Leaving the camera, the bar makes room for the disc again: a softer spring, so the four tabs glide apart.
        let leavingCamera = selection == .camera
        withAnimation(.spring(response: leavingCamera ? 0.42 : 0.38, dampingFraction: leavingCamera ? 0.86 : 0.78)) { selection = tab }
    }
}

/// The word sheet zooming out of its tile and back into it on close (iOS 18). Without a source
/// (opened from review, home, a reminder…) the sheet keeps the ordinary slide-up.
private struct DetailZoomTransition: ViewModifier {
    let id: String
    let namespace: Namespace.ID?

    @ViewBuilder
    func body(content: Content) -> some View {
        if let namespace {
            content.navigationTransition(.zoom(sourceID: id, in: namespace))
        } else {
            content
        }
    }
}

/// The tile a word sheet zooms out of (`AppRouter.openDetail(_:zoom: true)`). Harmless without a router.
struct DetailZoomSource: ViewModifier {
    @Environment(AppRouter.self) private var router: AppRouter?
    let id: String

    @ViewBuilder
    func body(content: Content) -> some View {
        if let namespace = router?.detailZoom {
            content.matchedTransitionSource(id: id, in: namespace)
        } else {
            content
        }
    }
}

extension View {
    /// Marks a word tile as the place its detail sheet zooms out of and back into.
    func detailZoomSource(_ id: String) -> some View {
        modifier(DetailZoomSource(id: id))
    }
}

/// The camera tab's blue icon tossed along an arc into the shutter's place, growing into the blue
/// disc with the white glyph on the way (~0.5 s). The real shutter then pops in and draws its ring.
private struct ShutterFlight: View {
    let from: CGPoint
    let to: CGPoint
    let onLanded: () -> Void

    @State private var progress: CGFloat = 0

    var body: some View {
        Color.clear
            .modifier(ShutterFlightPath(progress: progress, from: from, to: to))
            .allowsHitTesting(false)
            .onAppear {
                withAnimation(.timingCurve(0.3, 0, 0.25, 1, duration: 0.5)) { progress = 1 } completion: {
                    onLanded()
                }
            }
    }
}

private struct ShutterFlightPath: ViewModifier, Animatable {
    var progress: CGFloat
    let from: CGPoint
    let to: CGPoint

    var animatableData: CGFloat {
        get { progress }
        set { progress = newValue }
    }

    func body(content: Content) -> some View {
        let t = min(max(progress, 0), 1)
        let u = 1 - t
        // Quadratic Bézier: its midpoint sits ~60pt above the straight line (control lifted 2 × 60),
        // nudged sideways so a straight-up hop still reads as an arc.
        let control = CGPoint(x: (from.x + to.x) / 2 + 36, y: (from.y + to.y) / 2 - 120)
        let x = u * u * from.x + 2 * u * t * control.x + t * t * to.x
        let y = u * u * from.y + 2 * u * t * control.y + t * t * to.y
        let size = 24 + (ShutterButton.discSize - 24) * t
        let fill = min(1, t * 1.6)
        content
            .overlay {
                ZStack {
                    Circle().fill(ShutterButton.discFill).opacity(fill)
                    Image(systemName: "camera")
                        .font(.system(size: 19 + 3 * t, weight: .semibold))
                        .foregroundStyle(Theme.primary)
                        .opacity(1 - fill)
                    Image(systemName: "camera")
                        .font(.system(size: 19 + 3 * t, weight: .semibold))
                        .foregroundStyle(.white)
                        .opacity(fill)
                }
                .frame(width: size, height: size)
                .shadow(color: Theme.primary.opacity(0.35 * fill), radius: 10, y: 4)
                .position(x: x, y: y)
            }
    }
}

#if DEBUG
extension MainTabView {
    /// `-uiStore` (StoreShot): open the tab, and the word page, the App Store screenshot shows; then tell CI it has settled.
    func openStoreShot() async {
        guard StoreShot.isOn else { return }
        if StoreShot.portraitOnly {
            ScreenOrientation.refresh()
            for scene in UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }) {
                scene.requestGeometryUpdate(.iOS(interfaceOrientations: .portrait)) { _ in }
            }
        }
        if let t = StoreShot.tab, let tab = ["home": AppTab.home, "dex": .dex, "camera": .camera, "review": .review][t] {
            router.tab = tab
        }
        for _ in 0..<60 where !dex.hasLoaded { try? await Task.sleep(for: .milliseconds(250)) }
        if let id = StoreShot.word, let s = dex.sticker(id: id) {
            try? await Task.sleep(for: .milliseconds(600))
            router.detailSticker = s
        }
        // Pictures, the map's tiles and the sheet's rise.
        try? await Task.sleep(for: .seconds(4))
        StoreShot.ready()
    }
}
#endif



/// The word page's own guide layer (its steps light the page's parts: the jump chips, the settings button), the same
/// whether the page is presented or drawn in the tab screen.
private struct WordPageGuide: ViewModifier {
    let router: AppRouter
    let onNext: () -> Void
    let onSkip: () -> Void
    let onEnd: () -> Void
    let onBack: (() -> Void)?

    func body(content: Content) -> some View {
        content.overlayPreferenceValue(TourAnchorKey.self) { anchors in
            let _ = UITestTrace.tick("WordPageGuide.anchors")
            if router.tour.isWord {
                TourLayer(step: router.tour, anchors: anchors, onNext: onNext, onSkip: onSkip, onEnd: onEnd,
                          onBack: onBack, bottomClearance: 12, section: router.tour == .wordSection ? router.tourSection : nil)
                    .transition(.opacity)
            }
        }
    }
}
