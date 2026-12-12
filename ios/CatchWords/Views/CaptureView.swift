import SwiftUI
import PhotosUI
import AVFoundation
import CoreLocation

/// The camera tab: shoot → AI analyses → the words on their objects → tap one → celebration → 図鑑に追加.
/// (owner 2026-10-09: the camera only takes photos — no 検索 / スキャン modes, no card catch.)
struct CaptureView: View {
    @Environment(DexStore.self) private var dex
    @Environment(BookStore.self) private var books
    @Environment(PlanStore.self) private var plan
    @Environment(AppRouter.self) private var router

    /// The selfie's shutter has fired and the picture is on its way (a second press is ignored).
    @State private var selfieShooting = false
    @State private var camera = CameraService()
    @State private var vm = CaptureViewModel()
    @State private var focusPoint: CGPoint?
    @State private var shutterFlash: Bool = false
    @State private var pickerItem: PhotosPickerItem?
    /// A photo taken in 写真 mode that shows a page of text: read it as text, or catch it as a thing.
    @State private var pagePrompt: PagePrompt?
    @State private var showPending: Bool = false
    @State private var baseZoom: CGFloat = 1
    @State private var positionBeforeSelfie: AVCaptureDevice.Position = .back
    @AppStorage("selfie.mode") private var selfieMode: Bool = false
    /// The selfie's self-timer (0 = off), shared with the word page's selfie camera.
    @AppStorage(SelfieTimer.storageKey) private var selfieTimer: Int = 0
    @State private var selfieCountdown = SelfieCountdown()
    /// The selfie step's words have gone and スキップ sits small in the corner (`selfieChrome`).
    @State private var selfieCompact: Bool = false
    @Environment(\.appReduceMotion) private var reduceMotion
    /// The shutter flash (`#flash` 0 → 1 at 12% → 0, 480 ms ease-out), above every screen.
    @State private var shotFlash: Double?
    /// shoot(): the shutter and the viewfinder hide the moment the photo is taken.
    @State private var shooting: Bool = false
    /// A save started from the celebration is running: no second save, no going back meanwhile.
    @State private var saveInFlight: Bool = false
    /// The celebration's sticker on screen (global): the star flies into the dex from there.
    @State private var stickerFrame: CGRect?
    /// 写真｜文字 (owner 2026-11-28: 「写真と動画みたいにモードの切り替えで」): in 文字 the shutter reads the page's text into a
    /// wordbook (`TextScanView`) instead of catching an object.
    @State private var textMode: Bool = false
    /// When the mode was last switched (its name shows in the viewfinder for a moment); nil: not shown.
    @State private var modeBanner: Double?
    @Namespace private var modeNS
    /// 連続スキャン's review (`TextScanView`) is open over the camera.
    @State private var reviewOpen = false
    /// The words of the last page went into this book: a note over the viewfinder opens it (the camera stays in 文字).
    @State private var bookAdded: BookAddedNote.Item?
    /// 連続スキャン (owner 2026-12-06, 案 X): in 文字 mode the camera watches for a page and takes it when it is held still.
    @State private var scanner = PageScanner()
    /// A page is being taken (no second shot meanwhile).
    @State private var pageShooting = false
    /// A page just taken, flying from where it was on the viewfinder to the pile beside the shutter.
    @State private var flyingPage: FlyingPage?
    /// Where the viewfinder and the pile are on the screen (the flight's start and end).
    @State private var viewfinderFrame: CGRect = .zero
    @State private var pileFrame: CGRect = .zero
    /// The pile gives a little bounce as each page lands on it.
    @State private var pileBump = 0

    /// The pages taken and not added yet (on the router: kept while another tab is open).
    private var scan: TextScanSession { router.textScan }

    private var isMachine: Bool {
        switch vm.step {
        case .camera, .selfie, .processing, .failed: true
        default: false
        }
    }

    /// The words on the photo and the celebration are dark full-screen views too (no tab bar).
    private var isFullScreen: Bool { vm.step == .select || vm.step == .celebrate }

    /// `-uiDemo` (DEBUG, the UI tests on CI): the simulator has no camera, so the viewfinder shows a sample
    /// photo and the shutter takes it (the demo backend then answers the analysis offline).
    private var demoCamera: Bool {
        #if DEBUG
        return DemoBackend.isOn
        #else
        return false
        #endif
    }

    private var demoPhoto: UIImage? {
        #if DEBUG
        return StoreShot.cameraPhoto
            ?? UIImage(data: DemoImages.png(seed: "camera-sample", emoji: "🛵", text: "", transparent: false, size: 1024))
        #else
        return nil
        #endif
    }

    var body: some View {
        ZStack {
            stepView
            if let toast = vm.toast {
                VStack {
                    Text(toast)
                        .scaledFont(size: 14, weight: .medium)
                        .foregroundStyle(.white)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 10)
                        .background(Theme.toastInk.opacity(0.88), in: Capsule())
                        .padding(.top, 60)
                        .padding(.horizontal, 24)
                    Spacer()
                }
                .transition(.move(edge: .top).combined(with: .opacity))
                .allowsHitTesting(false)
                .zIndex(20)
            }
            if let item = bookAdded, vm.step == .camera {
                BookAddedNote(item: item) { openAddedBook(item) }
                    .transition(.move(edge: .top).combined(with: .opacity))
                    .zIndex(19)
            }
            if shutterFlash {
                Color.white.ignoresSafeArea().allowsHitTesting(false)
            }
            CCShutterFlash(start: shotFlash, calm: reduceMotion).zIndex(30)
        }
        .denseTypeSizeCap()  // the camera chrome is laid out around the viewfinder and the shutter
        // The tour's 撮る card reads which way the camera faces (`AppRouter.cameraFront`).
        .onChange(of: camera.position, initial: true) { _, p in router.cameraFront = p == .front }
        // The camera machine and the words on the photo are dark full-screen views; the choose screen and the GET
        // moment (film v6) are the light page.
        .statusBarTone(vm.step == .celebrate || (vm.step == .select && vm.lightStage) ? .dark
                       : (isMachine || isFullScreen ? .light : .automatic))
        .task { await startCamera() }
        .onAppear {
            LocationService.shared.requestPermissionIfNeeded()
            // Measuring starts with the camera, so the point is precise by the shutter.
            LocationService.shared.warmUp()
            syncChrome()
            SoundService.shared.warmTicks()   // the shutter plays from the tick engine
            SoundService.shared.prepareCatchSounds()
        }
        .onDisappear {
            UITestTrace.log("capture.disappear step=\(vm.step)")
            selfieCountdown.cancel()
            scanner.stop()
            camera.stop()
            LocationService.shared.coolDown()
            router.cameraImmersive = true
            router.tabBarHidden = false
            router.photoInFlight = false
            router.selfieStep = false
        }
        #if DEBUG
        // CI's measured catch (`AutoCatch`): the camera's shutter pressed by itself, the whole catch sampled from here.
        .task(id: vm.step == .camera && router.tab == .camera) {
            guard AutoCatch.isOn, vm.step == .camera, router.tab == .camera, let small = demoPhoto else { return }
            // The camera-sized photo made before the shutter, off the main thread (not part of what is measured).
            _ = await Task.detached(priority: .utility) { AutoCatch.photo(from: small) }.value
            try? await Task.sleep(for: .seconds(2.5))
            guard !Task.isCancelled, vm.step == .camera, router.tab == .camera, let round = AutoCatch.nextRound() else { return }
            UITestTrace.log("autocatch round \(round) shutter")
            MainProfiler.begin("catch \(round)")
            MainProfiler.mark("shutter")
            shoot()
        }
        #endif
        .task(id: vm.step == .selfie) {
            // Each selfie step starts with its words, which give way after a few seconds.
            guard vm.step == .selfie else { return }
            selfieCompact = false
            try? await Task.sleep(for: .seconds(Self.selfieChromeSeconds))
            guard !Task.isCancelled else { return }
            compactSelfieChrome()
        }
        .onChange(of: selfieTimer) { _, _ in compactSelfieChrome() }
        .onChange(of: vm.step) { old, step in
            UITestTrace.log("step \(old) -> \(step)")
            if step != .selfie { selfieCountdown.cancel() }
            router.photoInFlight = step == .processing
            router.selfieStep = step == .selfie
            syncChrome()
            if step == .select { router.advanceTour(from: .shoot, to: .pick) }
            if step == .celebrate {
                MainProfiler.mark("get")
                router.advanceTour(from: .pick, to: .detail)
                router.advanceTour(from: .choose, to: .detail)
                // The dex page the word lands on next: its squares are read into memory now, while the word is
                // celebrated, so the page never rises blank (owner 2026-10-15).
                if let w = vm.picked { dex.warmLanding(headword: w.headword, categoryKey: w.categoryKey) }
                // The photos go up while the word is celebrated: 図鑑に追加 then only saves the row.
                // A cut-out still being made is waited for, so the upload carries the sticker that is saved.
                // A re-encounter uploads its photos with its record (`DexStore.recordEncounter`).
                Task {
                    await vm.awaitCutout()
                    if vm.step == .celebrate, vm.owned == nil { vm.startUploads(using: dex) }
                }
            }
            shooting = false
            if step == .camera, router.tour.isCapture, router.tour != .shoot {
                withAnimation { router.tour = .shoot }
            }
            switch step {
            case .camera:
                if old == .selfie || camera.position != positionBeforeSelfie { camera.switchTo(positionBeforeSelfie) }
                // After a catch the dex is already open while this screen fades out (vm.reset 700 ms later):
                // never turn the camera back on behind another tab.
                if router.tab == .camera { Task { await startCamera() } }
            case .selfie:
                positionBeforeSelfie = camera.position
                camera.switchTo(.front)
                Task { await startCamera() }
            default:
                camera.stop()
            }
        }
        .onChange(of: pickerItem) { _, item in
            guard let item else { return }
            Task {
                if let data = try? await item.loadTransferable(type: Data.self),
                   let img = await ImageTools.downsampledInBackground(data) {
                    // A photo that loads after another catch has started is dropped (never replaces it).
                    if vm.step == .camera, textMode {
                        // A page from the library joins the pages taken, and the review opens on it.
                        scan.take(img)
                        reviewOpen = true
                    } else if vm.step == .camera {
                        // Named after where it was taken, not where the phone is now.
                        vm.photoLocation = LocationService.photoLocation(data)
                        // Not taken here: without its own location it gets none (check 2026-11-03 B2).
                        vm.photoNotHere = true
                        vm.photoTakenAt = nil
                        if await isPage(img) {
                            pagePrompt = PagePrompt(image: img, askSelfie: false, fromLibrary: true)
                        } else {
                            beginAnalyze(img, askSelfie: false)
                        }
                    }
                } else {
                    vm.showToast(L("写真を読み込めませんでした。"))
                }
                pickerItem = nil
            }
        }
        .onAppear(perform: appeared)
        .modifier(PagePromptDialog(prompt: $pagePrompt, onText: readAsText, onPhoto: catchAsPhoto))
        // The rewarded ad is loaded ahead once the day's last free catch is near (`CatchLimitSheet`).
        .task(id: plan.remainingToday) {
            if PlanStore.catchLimitEnabled, !plan.isPro, plan.remainingToday <= 1, plan.canEarnBonus {
                RewardedAds.shared.prepare()
            }
        }
        .onChange(of: router.openPending) { _, _ in takePendingRequest() }
        .fullScreenCover(isPresented: $reviewOpen, content: textScanCover)
        .onChange(of: reviewOpen) { _, open in
            // The next pages are being chosen: the last ones' note has had its time.
            if open { bookAdded = nil }
            scanner.paused = open || pageShooting
        }
        // 連続スキャン: the camera watches for pages while it is in 文字 and on screen.
        .onChange(of: scanWanted, initial: true) { _, wanted in setScanning(wanted) }
        .onChange(of: scan.notice) { _, n in if let n { vm.showToast(n.text) } }
        #if DEBUG
        // CI's 連続スキャン (`AutoScan`): the review opens a moment after the demo's last page was taken.
        .task(id: scan.pages.count) {
            guard AutoScan.isOn, scan.pages.count >= DemoScan.pageCount, !reviewOpen else { return }
            try? await Task.sleep(for: .seconds(2.2))
            guard !Task.isCancelled else { return }
            UITestTrace.log("autoscan review")
            reviewOpen = true
        }
        #endif
        .task(id: bookAdded?.id) {
            // The note goes after a while (the book is on the 図鑑 tab's shelf too).
            guard bookAdded != nil else { return }
            try? await Task.sleep(for: .seconds(7))
            guard !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: 0.25)) { bookAdded = nil }
        }
        .sheet(isPresented: $showPending) {
            PendingListView { item in
                showPending = false
                if item.isUnsaved {
                    // A word whose save failed (「保存待ち」): saved again as it is — never analyzed or chosen again.
                    retryUnsaved(item)
                    return
                }
                guard plan.canCatch else { router.showLimitReached(); return }
                vm.restore(item)
            }
            .presentationDetents([.medium, .large])
        }
    }

    @ViewBuilder
    private var stepView: some View {
        let _ = UITestTrace.log("capture.stepView \(vm.step)")
        switch vm.step {
        case .camera, .selfie:
            cameraMachine.transition(.opacity)
        case .processing, .select:
            // One view from the shutter to the tap (the scan runs over the same photo the tags land on).
            CandidatePickerView(vm: vm, scanning: vm.step == .processing).transition(.opacity)
        case .celebrate:
            CatchCelebrationView(vm: vm, saving: saveInFlight, onAdd: addToDex,
                                 onStickerFrame: { stickerFrame = $0 })
                // From the choose screen the GET moment goes on in the very same frame (CatchStageScene): no fade.
                .transition(vm.stageHandoff != nil ? AnyTransition.identity : AnyTransition.opacity)
        case .failed(let reason, let retryable):
            ZStack {
                MachineBackground()
                FailedView(reason: reason, retryable: retryable, offline: vm.failedOffline,
                           onRetry: { vm.retry() },
                           onHome: {
                               vm.keepPendingAndReset()
                               withAnimation { router.tab = .home }
                           },
                           onAgain: { vm.keepPendingAndReset() })
            }
        }
    }

    /// Whether a photo taken in 写真 mode is a page of text (not during the first-run tour or the automatic catch).
    private func isPage(_ img: UIImage) async -> Bool {
        guard router.tour == .off, !AutoCatch.isOn, !demoCamera else { return false }
        return await PageReader.hanCount(img) >= PageReader.pageHanCount
    }

    private func readAsText(_ p: PagePrompt) {
        withAnimation(.easeOut(duration: 0.2)) { textMode = true }
        scan.take(p.image)
        reviewOpen = true
    }

    private func catchAsPhoto(_ p: PagePrompt) {
        beginAnalyze(p.image, askSelfie: p.askSelfie)
    }

    private func appeared() {
        takePendingRequest()
        // The empty shelf's 「文字で撮る」.
        if router.cameraTextMode {
            router.cameraTextMode = false
            textMode = true
        }
    }

    /// 文字で撮る: the pages read and their words added (its own function: inline, the screen's long chain of modifiers
    /// was more than the compiler could type-check in time).
    private func textScanCover() -> some View {
        TextScanView(
            session: scan,
            onClose: { reviewOpen = false },
            onSwitchToPhoto: {
                reviewOpen = false
                textMode = false
            },
            onSaved: { bookId, title, stickerIds in textSaved(bookId: bookId, title: title, stickerIds: stickerIds) }
        )
    }

    /// Back to the camera, still in 文字, for the next page (owner 2026-12-06: 「単語帳に毎回移動してるけど、続けて取れるように、
    /// 単語帳のスキャンモードでとどまるようにして」); a note over the viewfinder opens the book. The words' explanations are
    /// written one after another meanwhile (owner 2026-11-28: 「図鑑に追加された後に詳しい意味がどんどん追加されるように」).
    private func textSaved(bookId: String, title: String, stickerIds: [String]) {
        dex.fillBookWords(stickerIds)
        textMode = true
        reviewOpen = false
        scan.clear()
        withAnimation(.spring(response: 0.36, dampingFraction: 0.84)) {
            bookAdded = BookAddedNote.Item(bookId: bookId, title: title, count: stickerIds.count)
        }
        Task { await books.load(force: true) }
    }

    /// The note's 「開く」: the book on the 図鑑 tab's shelf.
    private func openAddedBook(_ item: BookAddedNote.Item) {
        withAnimation(.easeOut(duration: 0.2)) { bookAdded = nil }
        Task {
            if books.book(item.bookId) == nil { await books.load(force: true) }
            router.openBook(item.bookId)
        }
    }

    private func takePendingRequest() {
        guard router.openPending else { return }
        router.openPending = false
        dex.refreshPending()
        if !dex.pending.isEmpty { showPending = true }
    }

    private func syncChrome() {
        router.cameraImmersive = isMachine
        // No tab bar through the whole catch (analyze, the words, the celebration).
        router.tabBarHidden = vm.step == .processing || isFullScreen
    }

    /// The real camera; never under `-uiDemo` (its sample photo stands in, `demoCamera`).
    private func startCamera() async {
        guard !demoCamera else { return }
        // The connection for the photo's request is opened while the learner frames the shot.
        NativeAPI.warmUp()
        await camera.start()
    }

    // MARK: Camera machine

    private var cameraMachine: some View {
        ZStack {
            MachineBackground()
            VStack(spacing: 0) {
                topBar
                ZStack(alignment: .bottom) {
                    previewLayer
                        .overlay {
                            // 連続スキャン: the page the camera sees, outlined (drawn by the scanner, frame by frame).
                            if textMode { PageQuadOverlay(scanner: scanner).allowsHitTesting(false) }
                        }
                    VStack(spacing: 10) {
                        if scanChrome, !scan.isEmpty {
                            ScanFoundPill(session: scan) { openReview() }
                                .transition(.scale(scale: 0.85).combined(with: .opacity))
                        }
                        // Zoom only means something on a live camera: not over 「許可されていません」/「起動できませんでした」.
                        if cameraLive { zoomPills.transition(.opacity) }
                    }
                    .padding(.bottom, 12)
                    .animation(.snappy(duration: 0.28), value: scan.isEmpty)
                }
                .overlay(alignment: .top) {
                    if scanChrome, bookAdded == nil {
                        ScanHintPill(scanner: scanner).padding(.top, 12)
                    }
                }
                .overlay {
                    if modeBanner != nil, vm.step == .camera {
                        modeBannerView.transition(.scale(scale: 0.9).combined(with: .opacity))
                    }
                }
                .clipShape(.rect(cornerRadius: 24, style: .continuous))
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(Self.screenSpace)) } action: { viewfinderFrame = $0 }
                .padding(.horizontal, 10)
                .padding(.top, 8)

                if showsModeRow {
                    modeRow.padding(.top, 14)
                }
                controls
                    .padding(.top, showsModeRow ? 12 : 22)
                    // Over the tab bar; with the bar as a rail at the side the shutter sits low, where the thumb is.
                    .padding(.bottom, router.barRoom(86, rail: 20))
            }
            // iPhone Duo open sideways: the viewfinder, the shutter and its buttons are centred on the fold, the room
            // the clock's strip takes on one side left free on the other (owner 2026-10-31: 「犬が折り目の真ん中に」).
            .padding(.leading, max(0, 2 * router.foldShift))
            .padding(.trailing, max(0, -2 * router.foldShift))
        }
        // A page just taken flies from the viewfinder to the pile (both measured in this space).
        .overlay { flyingLayer }
        .coordinateSpace(.named(Self.screenSpace))
    }

    /// The camera screen's own coordinates (the viewfinder, the pile and the flying page).
    private static let screenSpace = "capture.screen"

    @ViewBuilder
    private var flyingLayer: some View {
        if let f = flyingPage {
            FlyingPageView(page: f, to: pileFrame) { pageLanded(f) }
                .id(f.id)
        }
    }

    private var topBar: some View {
        ZStack {
            Text("CatchWords")
                .scaledFont(size: 17, weight: .semibold)
                .foregroundStyle(.white)
            HStack {
                if plan.isPro || PlanStore.catchLimitEnabled { usagePill }
                Spacer()
                if !dex.pending.isEmpty {
                    Button { showPending = true } label: {
                        Label("\(dex.pending.count)", systemImage: "tray.and.arrow.up.fill")
                            .scaledFont(size: 12, weight: .semibold)
                            .foregroundStyle(Theme.gold)
                            .padding(.horizontal, 10)
                            .frame(minHeight: 30)
                            .background(.white.opacity(0.1), in: Capsule())
                    }
                    .buttonStyle(PressableStyle())
                    .accessibilityLabel(L("解析待ち \(dex.pending.count)件"))
                }
            }
            .padding(.horizontal, 16)
        }
        .frame(minHeight: 36)
        .padding(.top, 4)
    }

    @ViewBuilder
    private var previewLayer: some View {
        if demoCamera {
            demoPreview
        } else {
            switch camera.state {
            case .running, .idle:
                livePreview
            case .denied:
                CameraMessageView(icon: "camera.fill", title: L("カメラの使用が許可されていません"),
                                  message: L("1. 下の「設定を開く」を押す\n2. 「カメラ」をオンにして、この画面に戻る"),
                                  buttonTitle: L("設定を開く")) {
                    if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
                }
            case .unavailable:
                CameraMessageView(icon: "camera.metering.unknown", title: L("カメラを起動できませんでした"),
                                  message: L("ほかのアプリがカメラを使っていたら閉じてから、もう一度試してください。写真アプリの画像からも集められます。"),
                                  buttonTitle: L("もう一度試す")) {
                    Task { await startCamera() }
                }
            }
        }
    }

    private var livePreview: some View {
        CameraPreview(session: camera.session, camera: camera) { point, device in
            camera.focus(at: device)
            Haptics.impact(.light, intensity: 0.5)
            focusPoint = point
            Task {
                try? await Task.sleep(for: .seconds(1.1))
                withAnimation(.easeOut(duration: 0.25)) { focusPoint = nil }
            }
        }
        .scaleEffect(x: camera.position == .front ? -1 : 1, y: 1)
        .gesture(MagnifyGesture()
            .onChanged { v in camera.setZoom(baseZoom * v.magnification) }
            .onEnded { _ in baseZoom = camera.zoom })
        .overlay {
            if vm.step == .camera, !shooting { ViewfinderBrackets().padding(36).allowsHitTesting(false) }
        }
        .overlay {
            if let focusPoint {
                RoundedRectangle(cornerRadius: 10)
                    .stroke(Theme.gold, lineWidth: 1.5)
                    .frame(width: 74, height: 74)
                    .position(focusPoint)
                    .transition(.scale(scale: 1.4).combined(with: .opacity))
                    .allowsHitTesting(false)
            }
        }
        .overlay { selfieChrome }
        .overlay {
            if vm.step == .selfie, let left = selfieCountdown.remaining { SelfieCountdownNumber(remaining: left) }
        }
        .background(Color.black)
    }

    /// `-uiDemo`: the sample photo the shutter takes, in place of the live camera.
    private var demoPreview: some View {
        Color.black
            .overlay {
                if textMode, AutoScan.isOn {
                    demoScanFeed
                } else if let img = demoPhoto {
                    // The whole photo, on a blur of itself: in a viewfinder of another shape (iPhone Duo held sideways)
                    // filling cut the subject off (owner 2026-10-30: 「犬の画像がサイズがあってないから犬が見切れてる」).
                    // The blur is a background, so its fill never sizes the frame the photo is fitted into.
                    Image(uiImage: img).resizable().scaledToFit()
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background { Image(uiImage: img).resizable().scaledToFill().blur(radius: 30).opacity(0.85) }
                        .allowsHitTesting(false)
                }
            }
            .clipped()
            .overlay {
                if vm.step == .camera, !shooting { ViewfinderBrackets().padding(36).allowsHitTesting(false) }
            }
            .overlay { selfieChrome }
            .overlay {
                if vm.step == .selfie, let left = selfieCountdown.remaining { SelfieCountdownNumber(remaining: left) }
            }
    }

    /// CI's 連続スキャン (`AutoScan`): the pages held under the simulator's camera.
    @ViewBuilder
    private var demoScanFeed: some View {
        #if DEBUG
        DemoScanFeed(scanner: scanner)
        #endif
    }

    /// The selfie step's words over the viewfinder (owner 2026-10-22: 「数秒したらスキップ以外の文字は消えて、スキップも小さく
    /// 右上に移動して。タイマーモードを押したらすぐ…」): 「ものと一緒に、もう一枚」 and a large スキップ at first; after
    /// `selfieChromeSeconds`, or at once when the timer is chosen or starts counting, only a small スキップ in the top-right
    /// corner, so the words never cover the selfie.
    @ViewBuilder
    private var selfieChrome: some View {
        if vm.step == .selfie {
            if selfieCompact {
                skipButton(small: true)
                    .padding(.top, 10)
                    .padding(.trailing, 10)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                    .transition(.opacity.combined(with: .scale(scale: 0.8, anchor: .topTrailing)))
            } else {
                selfiePrompt
                    .padding(.top, 48)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            }
        }
    }

    /// How long 「ものと一緒に、もう一枚」 stays before only the small スキップ is left.
    private static let selfieChromeSeconds: Double = 3

    private var selfiePrompt: some View {
        VStack(spacing: 18) {
            Text(L("ものと一緒に、もう一枚"))
                .scaledFont(size: 20, weight: .bold)
                .foregroundStyle(.white)
                .shadow(color: .black.opacity(0.5), radius: 6, y: 1)
            skipButton(small: false)
        }
        .transition(.opacity.combined(with: .move(edge: .top)))
    }

    private func skipButton(small: Bool) -> some View {
        Button {
            selfieCountdown.cancel()
            vm.finishSelfie(nil)
        } label: {
            Text(L("スキップ"))
                .scaledFont(size: small ? 13 : 16, weight: .medium)
                .foregroundStyle(.white)
                .padding(.horizontal, small ? 12 : 26)
                .frame(minHeight: small ? 30 : 44)
                .background(.black.opacity(0.35), in: Capsule())
                .background(.ultraThinMaterial, in: Capsule())
                // The small one keeps a finger-sized place to tap.
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(PressableStyle())
        .accessibilityIdentifier("selfie.skip")
    }

    private func compactSelfieChrome() {
        guard vm.step == .selfie, !selfieCompact else { return }
        withAnimation(.snappy(duration: 0.3)) { selfieCompact = true }
    }

    /// The camera is on (zoom and 切替 work).
    private var cameraLive: Bool { !demoCamera && camera.state == .running }
    /// The camera was refused or could not start (its message and button fill the viewfinder).
    private var cameraFailed: Bool { !demoCamera && (camera.state == .denied || camera.state == .unavailable) }
    /// Something to shoot: the live camera, or the demo's sample photo.
    private var canShoot: Bool { cameraLive || demoCamera }
    /// The guide's 撮る card (the camera and the selfie step) is on screen: the shutter waits until it has gone (4 s, or its
    /// ✕), so nothing is shot while the card covers the picture (owner 2026-11-08: 「白い解説が閉じる前に、シャッターボタンを
    /// 押して、画面を確認できないまま、変な画像を撮ってしまった」).
    private var tourHoldsShutter: Bool { router.tour == .shoot && router.tourCardVisible }

    /// 1× 2× 3× 5× (CameraZoomMeter): the lit stop follows pinch zoom too.
    private var zoomPills: some View {
        let stops: [CGFloat] = [1, 2, 3, 5]
        let nearest = stops.min { abs($0 - camera.zoom) < abs($1 - camera.zoom) } ?? 1
        return HStack(spacing: 4) {
            ForEach(stops, id: \.self) { z in
                let isOn = z == nearest
                Button {
                    Haptics.selection()
                    withAnimation(.snappy) { camera.setZoom(z) }
                    baseZoom = camera.zoom
                } label: {
                    // The display language's decimal mark (1.5× · 1,5×).
                    Text(isOn && abs(camera.zoom - z) > 0.05
                         ? "\(Double(camera.zoom).formatted(.number.precision(.fractionLength(1)).locale(L10n.locale)))×"
                         : "\(Int(z))×")
                        .font(.system(size: 12, weight: .semibold))
                        .monospacedDigit()
                        .foregroundStyle(isOn ? Theme.gold : .white.opacity(0.85))
                        .frame(width: 42, height: 32)
                        .background(isOn ? .white.opacity(0.16) : .clear, in: Capsule())
                }
                .buttonStyle(PressableStyle(scale: 0.9))
            }
        }
        .padding(4)
        .background(Theme.navyDeep.opacity(0.7), in: Capsule())
        .overlay(Capsule().stroke(.white.opacity(0.1), lineWidth: 1))
    }

    private var controls: some View {
        HStack(alignment: .top) {
            leftControl
                // The pile's place (a page taken flies there; on the first page it is still 写真's).
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(Self.screenSpace)) } action: { pileFrame = $0 }
            Spacer()
            // 文字 mode: the shutter is a magnifying glass (owner 2026-11-30: 「文字モードの時は虫眼鏡のアイコンにシャッター
            // ボタンが切り替わるように」 — a second icon laid over the camera made both unreadable).
            ShutterButton(enabled: canShoot && !tourHoldsShutter, arriving: router.shutterFlying,
                          icon: textMode && vm.step == .camera ? "magnifyingglass" : "camera") { shoot() }
                // 連続スキャン: the ring fills while a page is held still; the page is taken when it closes.
                .overlay { if scanChrome { ScanHoldRing(scanner: scanner) } }
                .opacity(shooting ? 0 : 1)
                .allowsHitTesting(!shooting)
                // The first tour's 撮る step lights the shutter and dims the rest. With the camera denied or
                // broken there is nothing to shoot, and the dim would cover 「設定を開く」/「もう一度試す」:
                // no spotlight then (TourLayer leaves the screen undimmed without its anchor). Outside the
                // tour the anchor stays: the camera tab's icon still flies into the shutter.
                .tourAnchor(.shutter, if: !(cameraFailed && router.tour == .shoot))
                .accessibilityIdentifier("camera.shutter")
            Spacer()
            rightControl
        }
        .animation(.snappy(duration: 0.28), value: showsPile)
        .padding(.horizontal, 44)
        // On a wide screen (iPhone Duo open) the 写真 / 切替 buttons stay as near the shutter as on an iPhone, not out
        // at the screen's edges (owner 2026-10-31: 「端すぎる」). An iPhone (≤ 440 pt) is unchanged.
        .frame(maxWidth: 440)
        .frame(maxWidth: .infinity)
    }

    /// 写真 — or, while pages are taken in 文字, the pile of them (it opens the review).
    @ViewBuilder
    private var leftControl: some View {
        if vm.step == .selfie {
            // Where 写真 was: the self-timer (no photo library for selfies).
            SelfieTimerMenu(seconds: $selfieTimer, onOpen: compactSelfieChrome)
                .disabled(selfieCountdown.isRunning)
        } else if showsPile {
            Button { openReview() } label: {
                PagePile(session: scan, hidden: flyingPage?.pageId, bump: pileBump)
            }
            .buttonStyle(PressableStyle(scale: 0.9))
            .transition(.scale(scale: 0.8).combined(with: .opacity))
        } else {
            PhotosPicker(selection: $pickerItem, matching: .images) {
                sideButton(icon: "photo.badge.plus", label: L("写真"))
            }
            .buttonStyle(PressableStyle(scale: 0.9))
            .transition(.opacity)
        }
    }

    /// 切替 — or, while pages are taken in 文字, 完了 (it opens the review).
    @ViewBuilder
    private var rightControl: some View {
        if showsPile {
            ScanDoneButton { openReview() }
                .transition(.scale(scale: 0.8).combined(with: .opacity))
        } else {
            Button { camera.toggle() } label: {
                sideButton(icon: "arrow.triangle.2.circlepath.camera", label: L("切替"))
            }
            .buttonStyle(PressableStyle(scale: 0.9))
            // Like the shutter: switching needs a running camera.
            .disabled(!cameraLive)
            .opacity(cameraLive ? 1 : 0.4)
            .transition(.opacity)
        }
    }

    private var usagePill: some View {
        Group {
            if plan.isPro {
                Label("PRO", systemImage: "infinity").foregroundStyle(Theme.gold)
            } else if plan.dailyLimit + plan.bonusToday <= 5 {
                HStack(spacing: 4) {
                    ForEach(0..<(plan.dailyLimit + plan.bonusToday), id: \.self) { i in
                        Circle()
                            .fill(i < plan.remainingToday ? Theme.primaryBright : .white.opacity(0.22))
                            .frame(width: 6, height: 6)
                    }
                }
            } else {
                // The welcome week (10 a day): a number reads better than ten dots.
                Text(L("今日あと\(plan.remainingToday)回")).foregroundStyle(.white)
            }
        }
        .scaledFont(size: 11, weight: .bold)
        .padding(.horizontal, 10)
        .frame(minHeight: 30)
        .background(.white.opacity(0.1), in: Capsule())
        .contentShape(Capsule())
        .onTapGesture { if PlanStore.paywallEnabled, !plan.isPro { router.showPaywall = true } else if !plan.isPro { router.showCatchLimit = true } }
        .accessibilityLabel(plan.isPro ? "Pro" : L("今日あと\(plan.remainingToday)回"))
    }

    /// The row under the viewfinder: 写真｜文字, or for the developer — whose 文字 lives in 学習 (owner 2026-12-10:
    /// 「カメラモード…文字検索モード…MTC のものはすべて、学習モードのところに固めてほしい」) — nothing while taking things,
    /// and in 文字 the way back (to 学習 when opened from there, else to 写真).
    private var showsModeRow: Bool {
        vm.step == .camera && router.tour == .off && (!StudyFeature.enabled || textMode)
    }

    @ViewBuilder private var modeRow: some View {
        if StudyFeature.enabled {
            HStack {
                StudyBackPill(title: router.textFromStudy ? L("学習") : L("カメラの切り替え：写真"), dark: true) {
                    Haptics.selection()
                    if router.textFromStudy {
                        router.backToStudy()
                    } else {
                        withAnimation(.spring(response: 0.32, dampingFraction: 0.82)) { textMode = false }
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 16)
        } else {
            modeStrip
        }
    }

    /// 写真｜文字 under the viewfinder, as the system camera's modes: the chosen one in yellow, a tap or a sideways swipe
    /// switches.
    private var modeStrip: some View {
        HStack(spacing: 10) {
            modeButton(L("カメラの切り替え：写真"), icon: "camera", on: !textMode) { setTextMode(false) }
            modeButton(L("カメラの切り替え：文字"), icon: "magnifyingglass", on: textMode) { setTextMode(true) }
        }
        .padding(3)
        .background(.white.opacity(0.08), in: Capsule())
        .frame(maxWidth: .infinity)
        .contentShape(Rectangle())
        .gesture(DragGesture(minimumDistance: 20).onEnded { g in
            // The developer's camera has no 写真｜文字 (文字 opens from 学習).
            guard !StudyFeature.enabled else { return }
            if g.translation.width < -30 { setTextMode(true) } else if g.translation.width > 30 { setTextMode(false) }
        })
        .accessibilityElement(children: .contain)
    }

    /// One mode: the chosen one yellow on a capsule that slides between them (owner 2026-11-30: 「切り替えの時に見づらいから
    /// ちゃんと切り替えたって分かるように」 — yellow text alone was easy to miss).
    private func modeButton(_ title: String, icon: String, on: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: icon).font(.system(size: 12, weight: .bold))
                Text(title).scaledFont(size: 14, weight: .semibold)
            }
            .foregroundStyle(on ? Color(hex: 0xFFD60A) : .white.opacity(0.75))
            .padding(.horizontal, 14)
            .frame(minHeight: 32)
            .background {
                if on {
                    Capsule().fill(.white.opacity(0.16))
                        .matchedGeometryEffect(id: "camera.mode", in: modeNS)
                }
            }
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
        .accessibilityIdentifier(on ? "camera.mode.on" : "camera.mode")
    }

    private func setTextMode(_ on: Bool) {
        guard textMode != on else { return }
        Haptics.selection()
        withAnimation(.spring(response: 0.32, dampingFraction: 0.82)) { textMode = on }
        // The mode said once in the middle of the viewfinder, as the system camera does.
        let shownAt = CCClock.now
        withAnimation(.easeOut(duration: 0.18)) { modeBanner = shownAt }
        Task {
            try? await Task.sleep(for: .milliseconds(1100))
            if modeBanner == shownAt { withAnimation(.easeIn(duration: 0.3)) { modeBanner = nil } }
        }
    }

    /// The mode just chosen, in the middle of the viewfinder for a moment.
    private var modeBannerView: some View {
        HStack(spacing: 8) {
            Image(systemName: textMode ? "magnifyingglass" : "camera")
                .font(.system(size: 17, weight: .bold))
            Text(textMode ? L("カメラの切り替え：文字") : L("カメラの切り替え：写真"))
                .scaledFont(size: 17, weight: .bold)
        }
        .foregroundStyle(Color(hex: 0xFFD60A))
        .padding(.horizontal, 18)
        .frame(minHeight: 44)
        .background(.black.opacity(0.55), in: Capsule())
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    // MARK: 連続スキャン

    /// The scan's parts are on the camera (文字, the camera itself — not the selfie or a catch).
    private var scanChrome: Bool { textMode && vm.step == .camera }

    /// The pages on the pile (one still flying there is not on it yet).
    private var pileCount: Int {
        let flying = flyingPage?.pageId.map { id in scan.pages.contains { $0.id == id } } ?? false
        return scan.pages.count - (flying ? 1 : 0)
    }

    /// The pile and 完了 take the place of 写真 and 切替 while pages are taken.
    private var showsPile: Bool { scanChrome && pileCount > 0 }

    /// The camera watches for pages: in 文字, on screen, with the back camera running (a page is read with the back
    /// camera), and not while the review is open. On CI's 連続スキャン (`AutoScan`) the demo's pages stand in.
    private var scanWanted: Bool {
        guard scanChrome, router.tab == .camera, !reviewOpen else { return false }
        if demoCamera { return AutoScan.isOn }
        return cameraLive && camera.position == .back
    }

    private func setScanning(_ on: Bool) {
        guard on else {
            scanner.stop()
            return
        }
        scanner.onShoot = { rect in takePage(from: rect, auto: true) }
        let store = dex
        scan.owned = { headword in store.stickers.contains { $0.word?.headword == headword } }
        scanner.paused = reviewOpen || pageShooting
        #if DEBUG
        if demoCamera {
            scanner.startDemo()
            return
        }
        #endif
        scanner.start(camera: camera)
    }

    /// 文字 mode's shutter: the page in view is taken now (and not again by itself).
    private func shootText() {
        takePage(from: scanner.isOn ? scanner.pageRect : nil, auto: false)
    }

    /// A page taken — by itself (held still) or by the shutter: it joins the pages taken, flies to the pile, and is read
    /// in its turn while the camera looks for the next. `rect`: where the page was on the viewfinder. Its own daily limit
    /// is counted by the server (words, not photos).
    private func takePage(from rect: CGRect?, auto: Bool) {
        guard !pageShooting, vm.step == .camera, textMode else { return }
        pageShooting = true
        scanner.paused = true
        if auto {
            // A short bright 「チッ」 where the system's click may be turned off (in Japan the system's own plays), and a
            // firm tap.
            if demoCamera || !camera.systemShutterSound { SoundService.shared.scanShot() }
            Haptics.impact(.rigid, intensity: 0.8)
        } else {
            shutterSound()
            Haptics.impact(.rigid, intensity: 0.8)
            scanner.tookByHand()
            let shotAt = CCClock.now
            shotFlash = shotAt
            Task {
                try? await Task.sleep(for: .milliseconds(600))
                if shotFlash == shotAt { shotFlash = nil }
            }
        }
        Task {
            defer {
                pageShooting = false
                scanner.paused = reviewOpen
            }
            #if DEBUG
            if demoCamera, AutoScan.isOn {
                guard let n = scanner.demoPage else { return }
                UITestTrace.log("autoscan page \(n + 1) \(auto ? "auto" : "shutter")")
                let model = DemoScan.model(n)
                fly(DemoScan.photo(n), from: rect, whole: false, page: model.id)
                scan.add(model)
                return
            }
            #endif
            guard let img = await capturePhoto() else { return }
            DexStore.saveToPhotosIfEnabled(img)
            // The flight draws a smaller copy (the 12 MP photo would be decoded and sent to the screen on the main thread).
            let small = await Task.detached(priority: .userInitiated) { ImageTools.resized(img, maxSide: 900, opaque: true) }.value
            let page = scan.take(img)
            fly(small, from: rect, whole: true, page: page.id)
        }
    }

    /// The page taken leaves the viewfinder for the pile (`FlyingPageView`); with less motion it is on the pile at once.
    private func fly(_ img: UIImage, from rect: CGRect?, whole: Bool, page: UUID) {
        let vf = viewfinderFrame
        guard !reduceMotion, vf.width > 0, pileFrame.width > 0 else {
            pileBump += 1
            return
        }
        // Without a page outlined (the shutter pressed over no page), the whole picture flies.
        let r = rect ?? CGRect(origin: .zero, size: vf.size)
        let from = r.offsetBy(dx: vf.minX, dy: vf.minY)
        flyingPage = FlyingPage(pageId: page, image: img, from: from, whole: whole ? vf : nil)
    }

    private func pageLanded(_ f: FlyingPage) {
        if flyingPage?.id == f.id { flyingPage = nil }
        pileBump += 1
        Haptics.impact(.soft, intensity: 0.6)
    }

    /// The pile, 完了 or 「見つけた言葉」: the review of every page taken.
    private func openReview() {
        guard !scan.isEmpty else { return }
        Haptics.selection()
        reviewOpen = true
    }

    private func sideButton(icon: String, label: String) -> some View {
        VStack(spacing: 5) {
            Image(systemName: icon)
                .font(.system(size: 19, weight: .regular))
                .frame(width: 44, height: 44)
                .background(.white.opacity(0.1), in: .rect(cornerRadius: 13, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 13, style: .continuous).stroke(.white.opacity(0.18), lineWidth: 1))
            Text(label).scaledFont(size: 11, weight: .medium)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
        .foregroundStyle(.white)
        // Both side buttons the same width, so the shutter between them sits on the row's middle (iPhone Duo's fold).
        .frame(width: 68)
    }

    // MARK: Actions

    /// The live camera's photo, or `-uiDemo`'s sample.
    private func capturePhoto() async -> UIImage? {
        #if DEBUG
        if demoCamera, AutoCatch.isOn, let small = demoPhoto { return AutoCatch.photo(from: small) }
        #endif
        if demoCamera { return demoPhoto }
        return await camera.capture()
    }

    /// The app's shutter, unless the system's own click plays (and may not be silenced) on this device.
    private func shutterSound() {
        if demoCamera || !camera.systemShutterSound { SoundService.shared.shutter() }
    }

    private func shoot() {
        if vm.step == .selfie {
            // With the timer on, the shutter starts the count; a second press stops it.
            if selfieCountdown.isRunning {
                Haptics.selection()
                selfieCountdown.cancel()
                return
            }
            // A second press while the selfie is being taken is ignored (check 2026-11-03 H8: it took a second picture
            // at once, which came back empty and replaced the real selfie).
            guard !selfieShooting else { return }
            compactSelfieChrome()
            selfieCountdown.start(selfieTimer) {
                guard vm.step == .selfie, !selfieShooting else { return }
                selfieShooting = true
                shutterSound()
                flash()
                Task {
                    let shot = await capturePhoto()
                    selfieShooting = false
                    vm.finishSelfie(shot)
                }
            }
            return
        }
        if textMode {
            shootText()
            return
        }
        guard plan.canCatch else { router.showLimitReached(); return }
        // The shutter sound, the white flash, the shutter and viewfinder hide.
        shutterSound()
        let shotAt = CCClock.now
        shotFlash = shotAt
        shooting = true
        Task {
            // The flash is over after 480 ms: drop it so its TimelineView stops redrawing.
            try? await Task.sleep(for: .milliseconds(600))
            if shotFlash == shotAt { shotFlash = nil }
        }
        Task {
            if let img = await capturePhoto() {
                vm.photoLocation = nil
                vm.photoNotHere = false
                vm.photoTakenAt = nil
                DexStore.saveToPhotosIfEnabled(img)
                // A page taken in 写真 mode (the switch forgotten): asked before the photo is analysed.
                if await isPage(img) {
                    shooting = false
                    pagePrompt = PagePrompt(image: img, askSelfie: selfieMode && !AutoCatch.isOn, fromLibrary: false)
                    return
                }
                beginAnalyze(img, askSelfie: selfieMode && !AutoCatch.isOn)
            } else {
                shooting = false
            }
        }
    }

    private func flash() {
        Haptics.impact(.rigid)
        withAnimation(.easeOut(duration: 0.05)) { shutterFlash = true }
        Task {
            try? await Task.sleep(for: .milliseconds(90))
            withAnimation(.easeOut(duration: 0.3)) { shutterFlash = false }
        }
    }

    /// 「保存待ち」 tapped in the list: the same save again (`DexStore.retryUnsaved`); the result is told over every tab.
    private func retryUnsaved(_ item: PendingCatch) {
        let store = dex, nav = router
        Task {
            do {
                try await store.retryUnsaved(pendingId: item.id)
                Haptics.success()
                nav.showNotice(L("図鑑に保存しました"))
            } catch is CancellationError {
                // Already being saved (the automatic retry): nothing to tell.
            } catch {
                Haptics.warning()
                nav.showNotice(L("まだ保存できていません：\(SaveFailure.message(for: error))"), seconds: 5)
            }
            store.refreshPending()
        }
    }

    private func beginAnalyze(_ img: UIImage, askSelfie: Bool) {
        guard plan.canCatch else { router.showLimitReached(); return }
        vm.analyze(img, askSelfie: askSelfie)
        dex.refreshPending()
    }

    /// 「図鑑に追加」. The dex opens at once (`CatchLanding`) on a provisional entry while the catch is saved behind
    /// it through the app's own path (photo and cut-out uploads, saveSticker): the learner never waits on the
    /// network after the tap (owner report 2026-10-04). Only the cut-out is awaited here (started at the tap on the
    /// word, so usually ready). The card's details are no longer waited for (owner 2026-10-10: 「ただ待たされる
    /// 時間は苦痛」 — the card took several seconds and sometimes failed, which stopped the catch): a card not here
    /// yet is saved from the word's own fields and filled in behind the dex when it arrives (`DexStore.fillCard`).
    /// Safety kept: the photo stays in 「解析待ち」 (hidden) until the save is done; a failed save removes the
    /// provisional entry, gives the catch back to the plan, shows the photo in 「解析待ち」 again and says why.
    private func addToDex() async -> Bool {
        guard !saveInFlight, vm.step == .celebrate, let want = vm.picked else { return false }
        saveInFlight = true
        defer { saveInFlight = false }
        // Cut-out mode: the sticker is cut before it goes into the dex (never a half-done cut).
        await vm.awaitCutout()
        // Another word was chosen (or the screen left) meanwhile: this tap belongs to the old one.
        guard vm.picked == want, vm.step == .celebrate else { return false }
        // A word already in the dex: its new photo goes to that word (the same finale, on its own square).
        if let owned = vm.owned { return recordReencounter(owned) }
        let cardLater = vm.cardStillComing
        guard let d = vm.details ?? vm.provisionalDetails(), let draft = vm.draft(details: d) else {
            vm.showToast(L("保存に失敗しました"))
            return false
        }
        guard let local = dex.addProvisional(draft) else {
            vm.showToast(L("保存に失敗しました"))
            return false
        }
        // The squares around the word's place are read into memory while the dex page rises.
        dex.warmLanding(headword: want.headword, categoryKey: d.categoryKey)
        plan.recordCatch()
        let pendingId = vm.detachPendingForSave()
        // Photos uploaded while the celebration was on screen now belong to this save (`reset` must not delete them).
        vm.handOffUploads(to: draft)
        if router.tour == .peel || router.tour == .detail {
            // The first tour: the cut-out goes onto the home's album first (owner 2026-10-28: 「ホーム画面にその撮った
            // ものが切り抜かれてホーム画面に追加される流れ」); the 図鑑 is its next stop.
            router.tourStickerId = local.sticker.id
            Self.landOnHome(router: router)
        } else {
            // The sticker itself leaves the stage and flies into the word's slot in the dex (film v6).
            if let f = stickerFrame {
                router.catchStar = CatchStar(center: CGPoint(x: f.midX, y: f.midY), size: 52, k: 1,
                                             image: vm.cutout ?? vm.stickerFallback(), box: f.size)
            }
            // The dex page rises over this screen, then the camera is put back.
            CatchLanding.land(stickerId: local.sticker.id, router: router, calm: reduceMotion,
                              goal: CatchGoal.make(headword: want.headword, stickers: dex.stickers, lang: NativeAPI.targetLanguage))
        }
        // This screen goes away with the tab: the background save holds what it needs itself.
        let model = vm, store = dex, planStore = plan, nav = router
        // The cut-out of this catch, for a praise that says the learner was the first to catch it.
        let cutout = vm.cutout ?? vm.stickerFallback()
        Task {
            try? await Task.sleep(for: .milliseconds(700))
            model.reset()
        }
        Task {
            await Self.finishSave(draft, provisional: local.sticker.id, ts: local.ts, pendingId: pendingId,
                                  cardLater: cardLater, cutout: cutout, dex: store, plan: planStore, router: nav)
        }
        return true
    }

    /// A re-encounter (web `ReencounterPanel`, its save moved here from the re-encounter card it had): no quiz — the new
    /// photo, its cut-out (waited for, like a new catch's) and where it was met are added to the word already in the
    /// dex (encounter count + 1), and the review date is not moved. The sticker flies into the word's own square with
    /// the same finale as a new word, without NEW, counters or goal toast (`alreadyCaught`).
    ///
    /// Owner 2026-10-11 (「同じ単語の画像を撮ったときに、追加するまでに時間が無駄にかかる」): nothing waits for the network.
    /// The dex shows the photo at once (`DexStore.recordEncounter`), and the upload and the record finish behind the
    /// screens — owned by this task, not by the screen, so leaving it never stops them. As for a new word
    /// (`finishSave`): the photo is handed from the camera to the save (hidden in 「解析待ち」 meanwhile), goes when it is
    /// recorded, and only a failure is told (a notice over every tab; the photo is back in 「解析待ち」 to try again).
    private func recordReencounter(_ owned: OwnedWord) -> Bool {
        guard vm.reencCount == nil else { return false }
        vm.reencCount = owned.encounterCount + 1
        let pendingId = vm.detachPendingForSave()
        let photo = vm.photo, cutout = vm.cutout, location = vm.location, placeName = vm.placeName
        let store = dex, nav = router
        Task {
            await Self.finishRecord(owned: owned, photo: photo, cutout: cutout, location: location, placeName: placeName,
                                    pendingId: pendingId, dex: store, router: nav)
        }
        if router.tour == .peel || router.tour == .detail {
            router.tourStickerId = owned.stickerId
            Self.landOnHome(router: router)
        } else {
            // The sticker itself leaves the stage and flies into the word's square in the dex (film v6).
            if let f = stickerFrame {
                router.catchStar = CatchStar(center: CGPoint(x: f.midX, y: f.midY), size: 52, k: 1,
                                             image: vm.cutout ?? vm.stickerFallback(), box: f.size)
            }
            CatchLanding.land(stickerId: owned.stickerId, router: router, calm: reduceMotion, alreadyCaught: true)
        }
        let model = vm
        Task {
            try? await Task.sleep(for: .milliseconds(700))
            model.reset()
        }
        return true
    }

    /// The tour's catch: the home screen comes up, where the cut-out is pasted onto today's album (`albumPasteID`).
    private static func landOnHome(router: AppRouter) {
        router.catchStar = nil
        withAnimation(.spring(response: 0.5, dampingFraction: 0.9)) {
            router.tab = .home
            router.tour = .homeAdded
        }
    }

    private static func finishRecord(owned: OwnedWord, photo: UIImage?, cutout: UIImage?, location: CLLocation?,
                                     placeName: String?, pendingId: String?, dex: DexStore, router: AppRouter) async {
        do {
            _ = try await dex.recordEncounter(owned: owned, photo: photo, cutout: cutout,
                                              location: location, placeName: placeName)
            if let pid = pendingId {
                PendingQueue.shared.remove(id: pid)
                PendingRetry.shared.forget(pid)
            }
            dex.refreshPending()
        } catch let error where DexStore.isAccountChanged(error) {
            // Signed out (or into another account) meanwhile: the photo stays with the account that took it.
            if let pid = pendingId { PendingQueue.shared.setSaving(pid, false) }
        } catch {
            DevLog.shared.add("encounter", "\(owned.headword): \(APIError.describe(error))")
            let failed = L("記録に失敗しました")
            let reason = (error as? LocalizedError)?.errorDescription ?? ""
            if let pid = pendingId {
                PendingQueue.shared.updateReason(id: pid, reason: failed)
                PendingQueue.shared.setSaving(pid, false)
            }
            dex.refreshPending()
            Haptics.warning()
            router.showNotice(reason.isEmpty || reason == failed ? failed : L("記録に失敗しました\n\(reason)"))
        }
    }

    /// The save, behind the dex. Success: the provisional entry becomes the saved sticker (the landing and the
    /// tour follow it; a word page opened on it meanwhile turns into it in place, `DexStore.current`) and the
    /// queued photo goes. Failure: the word stays in the dex as 「保存待ち」 (owner 2026-10-15: after 「保存に失敗しました。
    /// ネットワークに接続できませんでした」 花束 and 草莓蛋糕 were gone from the dex) — its word, card, photos and the photos
    /// already in storage are kept with the photo in 「解析待ち」 — and it is saved again on its own (`PendingRetry`: when
    /// the connection comes back, when the app comes to the front, after a while) or from its page, with the same
    /// `client_catch_id` so it is never saved twice. The learner reads what really happened; the real error goes to the
    /// developer log (`DevLog`).
    /// `cardLater`: the card still being generated when it was saved from the word's own fields; its notes are
    /// filled into the saved word when it arrives (a card that fails leaves the word as saved — the detail page
    /// writes the notes when it is opened, as for any word without them).
    private static func finishSave(_ draft: CatchDraft, provisional: String, ts: Int, pendingId: String?,
                                   cardLater: Task<CardDetails?, Never>? = nil, cutout: UIImage? = nil,
                                   dex: DexStore, plan: PlanStore, router: AppRouter) async {
        do {
            let outcome = try await dex.save(draft, ts: ts, replacing: provisional, holdCategory: true) { saved in
                if let l = router.landing, l.stickerId == provisional { l.stickerId = saved.id }
                if router.tourStickerId == provisional { router.tourStickerId = saved.id }
            }
            // Its square stays in the category it landed in while the landing plays, then goes where the server filed it.
            let savedId = outcome.sticker.id
            Task {
                var waited = 0
                while router.landing?.stickerId == savedId, waited < 40 {
                    try? await Task.sleep(for: .milliseconds(200))
                    waited += 1
                }
                dex.settleLanding(savedId)
            }
            // A new word: the praise flow decides whether this one is praised (rarely) or asks for a review.
            if case .created(let saved) = outcome {
                router.caughtNew = CaughtWord(wordId: saved.wordId, headword: draft.candidate.headword, image: cutout)
            }
            if let cardLater, case .created(let saved) = outcome, !saved.wordId.isEmpty {
                Task { if let card = await cardLater.value { await dex.fillCard(wordId: saved.wordId, card: card) } }
            }
            if let pid = pendingId {
                PendingQueue.shared.remove(id: pid)
                PendingRetry.shared.forget(pid)
            }
            dex.refreshPending()
        } catch let error where DexStore.isAccountChanged(error) {
            // Signed out (or into another account) during the save: the provisional entry and the plan count
            // were cleared with the old account; the new one is told nothing about it.
            dex.discardProvisional(provisional)
            if router.detailSticker?.id == provisional { router.detailSticker = nil }
            if let pid = pendingId { PendingQueue.shared.setSaving(pid, false) }
        } catch {
            DevLog.shared.add("save", SaveFailure.log(error, headword: draft.candidate.headword))
            if let pid = dex.keepUnsaved(draft, provisional: provisional, ts: ts, pendingId: pendingId, error: error) {
                PendingRetry.shared.noteFailedSave(pid, error: error)
                // The card still being generated: kept for the next try when it comes (the word is then saved with it).
                if let cardLater {
                    Task {
                        guard let card = await cardLater.value, let raw = card.raw else { return }
                        PendingQueue.shared.updateSave(id: pid) { s in
                            s.card = raw
                            s.categoryKey = card.categoryKey
                            s.exampleSentence = card.exampleSentence
                            s.exampleTranslation = card.exampleTranslation
                        }
                    }
                }
                dex.refreshPending()
                Haptics.warning()
                router.showNotice(L("まだ保存できていません：\(SaveFailure.message(for: error))\n図鑑に「保存待ち」で残してあります。あとで自動でもう一度保存します。"),
                                  seconds: 6)
            } else {
                // Nothing could be kept for a retry (no card at all): the entry goes and the catch is not counted.
                dex.discardProvisional(provisional)
                plan.undoCatch()
                if router.tourStickerId == provisional { router.tourStickerId = nil }
                if router.detailSticker?.id == provisional { router.detailSticker = nil }
                if let pid = pendingId {
                    PendingQueue.shared.updateReason(id: pid, reason: SaveFailure.message(for: error))
                    PendingQueue.shared.setSaving(pid, false)
                }
                dex.refreshPending()
                router.showNotice(L("保存に失敗しました\n\(SaveFailure.message(for: error))"))
            }
        }
    }
}

/// The camera "machine": deep navy with a faint dot grid (never a flat fill).
struct MachineBackground: View {
    var body: some View {
        ZStack {
            LinearGradient(colors: [Color(hex: 0x0C2346), Theme.navyDeep], startPoint: .top, endPoint: .bottom)
            Canvas { ctx, size in
                let step: CGFloat = 7
                var y: CGFloat = 0
                while y < size.height {
                    var x: CGFloat = 0
                    while x < size.width {
                        ctx.fill(Path(ellipseIn: CGRect(x: x, y: y, width: 1, height: 1)), with: .color(.white.opacity(0.05)))
                        x += step
                    }
                    y += step
                }
            }
        }
        .ignoresSafeArea()
    }
}

/// Four white corner brackets framing the subject.
struct ViewfinderBrackets: View {
    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width, h = geo.size.height, l: CGFloat = 26, r: CGFloat = 10
            Path { p in
                p.move(to: CGPoint(x: 0, y: l)); p.addLine(to: CGPoint(x: 0, y: r))
                p.addQuadCurve(to: CGPoint(x: r, y: 0), control: .zero); p.addLine(to: CGPoint(x: l, y: 0))
                p.move(to: CGPoint(x: w - l, y: 0)); p.addLine(to: CGPoint(x: w - r, y: 0))
                p.addQuadCurve(to: CGPoint(x: w, y: r), control: CGPoint(x: w, y: 0)); p.addLine(to: CGPoint(x: w, y: l))
                p.move(to: CGPoint(x: w, y: h - l)); p.addLine(to: CGPoint(x: w, y: h - r))
                p.addQuadCurve(to: CGPoint(x: w - r, y: h), control: CGPoint(x: w, y: h)); p.addLine(to: CGPoint(x: w - l, y: h))
                p.move(to: CGPoint(x: l, y: h)); p.addLine(to: CGPoint(x: r, y: h))
                p.addQuadCurve(to: CGPoint(x: 0, y: h - r), control: CGPoint(x: 0, y: h)); p.addLine(to: CGPoint(x: 0, y: h - l))
            }
            .stroke(.white.opacity(0.9), style: StrokeStyle(lineWidth: 2, lineCap: .round))
        }
    }
}

/// Deep-blue disc (the brand primary) with a white ring and a white camera glyph. While the camera tab's
/// icon is flying in (`arriving`) the disc waits hidden, then pops in with a small bounce while its white
/// ring draws round.
struct ShutterButton: View {
    var enabled: Bool
    /// The tab bar's camera icon is still on its way here (MainTabView's shutter flight).
    var arriving: Bool = false
    /// The disc's symbol: the camera, or the magnifying glass in 文字 mode.
    var icon: String = "camera"
    let action: () -> Void
    @State private var pressed: Bool = false
    @State private var ring: CGFloat = 1
    @State private var pop: CGFloat = 1

    /// Shared with the flight so the flying disc lands as exactly this one.
    static let discSize: CGFloat = 66
    static let discFill = LinearGradient(colors: [Theme.primary, Theme.primaryDeep], startPoint: .top, endPoint: .bottom)

    var body: some View {
        Button(action: action) {
            ZStack {
                Circle().fill(Theme.primary.opacity(0.35)).frame(width: 84, height: 84).blur(radius: 10)
                Circle()
                    .trim(from: 0, to: ring)
                    .stroke(.white, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .frame(width: 74, height: 74)
                Circle()
                    .fill(Self.discFill)
                    .frame(width: Self.discSize, height: Self.discSize)
                    .overlay(
                        Image(systemName: icon)
                            .font(.system(size: icon == "camera" ? 22 : 24, weight: .semibold))
                            .foregroundStyle(.white)
                            .contentTransition(.symbolEffect(.replace))
                    )
                    .scaleEffect(pressed ? 0.88 : 1)
            }
            .frame(width: 88, height: 88)
            .scaleEffect(pop)
            .opacity(arriving ? 0 : 1)
            .contentShape(Circle())
        }
        .buttonStyle(ShutterStyle(pressed: $pressed))
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.45)
        .accessibilityLabel(L("撮影"))
        .animation(.easeInOut(duration: 0.25), value: icon)
        .onAppear { if arriving { ring = 0 } }
        .onChange(of: arriving) { _, isArriving in
            guard !isArriving else { ring = 0; return }
            // Landed: a small overshoot bounce while the ring draws in clockwise from the top.
            withAnimation(.easeOut(duration: 0.12)) { pop = 1.1 } completion: {
                withAnimation(.spring(response: 0.3, dampingFraction: 0.55)) { pop = 1 }
            }
            withAnimation(.easeOut(duration: 0.38)) { ring = 1 }
        }
    }
}

private struct ShutterStyle: ButtonStyle {
    @Binding var pressed: Bool
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .onChange(of: configuration.isPressed) { _, p in
                withAnimation(.spring(response: 0.22, dampingFraction: 0.6)) { pressed = p }
            }
    }
}

struct CameraMessageView: View {
    let icon: String
    let title: String
    let message: String
    let buttonTitle: String?
    let action: () -> Void

    var body: some View {
        ZStack {
            Theme.navyCard
            VStack(spacing: 14) {
                Image(systemName: icon).font(.system(size: 42)).foregroundStyle(Theme.primaryBright)
                Text(title).scaledFont(size: 20, weight: .bold).foregroundStyle(.white)
                Text(message).scaledFont(size: 14).foregroundStyle(.white.opacity(0.7)).multilineTextAlignment(.center)
                if let buttonTitle {
                    PrimaryButton(title: buttonTitle, action: action).frame(maxWidth: 240).padding(.top, 8)
                }
            }
            .padding(32)
        }
    }
}

/// Web `OfflineSavedPanel` (capture.tsx): the photo was kept in "解析待ち" when analysis failed.
/// The reason is always shown — a 401 or a broken image must not look like "just try later".
struct FailedView: View {
    @Environment(AppRouter.self) private var router: AppRouter?
    let reason: String
    let retryable: Bool
    let offline: Bool
    let onRetry: () -> Void
    let onHome: () -> Void
    let onAgain: () -> Void

    var body: some View {
        VStack(spacing: 16) {
            Spacer()
            Image(systemName: offline ? "wifi.slash" : "sparkles")
                .font(.system(size: 40, weight: .semibold))
                .foregroundStyle(Theme.gold)
            Text(L("解析できなかったので写真を預かりました"))
                .scaledFont(size: 20, weight: .bold)
                .foregroundStyle(.white)
                .multilineTextAlignment(.center)
            Text(L("あとでホームの「解析待ち」から続きができます。撮った瞬間は逃していません。"))
                .scaledFont(size: 14)
                .foregroundStyle(.white.opacity(0.8))
                .multilineTextAlignment(.center)
            Text(L("理由: \(reason)"))
                .scaledFont(size: 12)
                .foregroundStyle(.white.opacity(0.6))
                .multilineTextAlignment(.center)
            VStack(spacing: 10) {
                if retryable { PrimaryButton(title: L("いますぐもう一度試す"), icon: "arrow.clockwise", action: onRetry) }
                secondary(L("ホームへ"), action: onHome)
                secondary(L("もう一枚撮る"), action: onAgain)
            }
            .padding(.top, 8)
            Spacer()
        }
        .padding(28)
        .padding(.bottom, router?.barRoom(80, rail: 0) ?? 80)
    }

    private func secondary(_ title: String, action: @escaping () -> Void) -> some View {
        Button(title, action: action)
            .scaledFont(size: 15, weight: .semibold)
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity, minHeight: 50)
            .background(.white.opacity(0.1), in: .rect(cornerRadius: 16))
            .buttonStyle(PressableStyle())
    }
}

struct PendingListView: View {
    @Environment(DexStore.self) private var dex
    @Environment(PlanStore.self) private var plan
    let onRestore: (PendingCatch) -> Void

    var body: some View {
        NavigationStack {
            List {
                ForEach(dex.pending) { item in
                    Button { onRestore(item) } label: {
                        HStack(spacing: 12) {
                            if let img = PendingQueue.shared.thumbnail(for: item) {
                                Color.clear.frame(width: 56, height: 56)
                                    .overlay { Image(uiImage: img).resizable().scaledToFill().allowsHitTesting(false) }
                                    .clipShape(.rect(cornerRadius: 10))
                            }
                            VStack(alignment: .leading, spacing: 4) {
                                if let word = item.save?.candidate.headword {
                                    // A word whose save failed: it is in the dex already, waiting to be saved.
                                    Text(Self.wordRun(L("保存待ち：\(word)"), word: word))
                                        .scaledFont(size: 15, weight: .semibold)
                                        .foregroundStyle(Theme.primaryInk)
                                }
                                Text(item.createdAt, format: .dateTime.month().day().hour().minute().locale(L10n.locale))
                                    .scaledFont(size: item.isUnsaved ? 12 : 15, weight: item.isUnsaved ? .regular : .semibold)
                                    .foregroundStyle(item.isUnsaved ? Theme.muted : Theme.foreground)
                                Text(L10n.readerSafe(item.reason, fallback: L("解析待ちの写真"))).scaledFont(size: 12).foregroundStyle(Theme.muted).lineLimit(2)
                            }
                            Spacer()
                            Image(systemName: item.isUnsaved ? "icloud.and.arrow.up.fill" : "arrow.clockwise.circle.fill")
                                .font(.title2).foregroundStyle(Theme.primary)
                        }
                    }
                    .accessibilityIdentifier(item.isUnsaved ? "pending.unsaved" : "pending.photo")
                    .swipeActions {
                        Button(L("削除"), role: .destructive) {
                            if item.isUnsaved {
                                // Its word leaves the dex too (it was never saved), and the catch is not counted.
                                dex.discardUnsaved(pendingId: item.id)
                                plan.undoCatch()
                            } else {
                                PendingQueue.shared.remove(id: item.id)
                            }
                            dex.refreshPending()
                        }
                    }
                }
            }
            .navigationTitle(L("解析待ちの写真"))
            .navigationBarTitleDisplayMode(.inline)
        }
    }

    /// `line` with `word` (the learning language) in the Taiwan shapes, the rest in the display language's.
    private static func wordRun(_ line: String, word: String) -> AttributedString {
        var out = AttributedString(line)
        if TaiwanGlyphs.hasHan(word), let r = out.range(of: word, options: .backwards) {
            out[r].languageIdentifier = TaiwanGlyphs.identifier
        }
        return out
    }
}

/// A photo in 写真 mode that is really a page (owner 2026-11-28: 「切り替えを忘れた人を想定する」).
struct PagePrompt: Identifiable {
    let id = UUID()
    let image: UIImage
    let askSelfie: Bool
    let fromLibrary: Bool
}

/// 「文字がたくさん写っています」: read the page's words into a wordbook, or catch the photo as a thing.
private struct PagePromptDialog: ViewModifier {
    @Binding var prompt: PagePrompt?
    let onText: (PagePrompt) -> Void
    let onPhoto: (PagePrompt) -> Void

    func body(content: Content) -> some View {
        content.confirmationDialog(L("文字がたくさん写っています"),
                                   isPresented: Binding(get: { prompt != nil }, set: { if !$0 { prompt = nil } }),
                                   titleVisibility: .visible, presenting: prompt) { p in
            Button(L("文字として読む")) { onText(p) }
            Button(L("物として撮る")) { onPhoto(p) }
            Button(L("キャンセル"), role: .cancel) {}
        } message: { _ in
            Text(L("教科書や本の頁なら、文字として読むと、読み取った言葉を単語帳に入れられます。"))
        }
    }
}
