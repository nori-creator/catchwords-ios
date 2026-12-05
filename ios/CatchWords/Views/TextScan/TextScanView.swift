import SwiftUI

/// 文字で撮る単語帳 (owner 2026-11-28〜29, the decided design https://claude.ai/artifact/Mmh4aFcpzAKNb774DV2XM5 and its
/// later choices): the photo small at the top, a blue-white line running over it from left to right until every word has
/// come, each word read marked by an underline (A 下線 — marks never overlap), and the words added below the photo one
/// by one as they arrive: the characters with their reading as the app writes it, the meaning, a speaker. All are ticked
/// at first except names and words already in the dex; 「n語を単語帳に追加」 adds them in one go.
struct TextScanView: View {
    @State var model: TextScanModel
    /// Back to the camera (✕).
    let onClose: () -> Void
    /// 「写真に切り替える」 for a photo with no characters (taken in 文字 mode by mistake).
    let onSwitchToPhoto: () -> Void
    /// The words were added: the book they went into and their stickers (the 図鑑 tab's shelf opens it).
    var onSaved: (_ bookId: String, _ stickerIds: [String]) -> Void = { _, _ in }

    @Environment(\.appReduceMotion) private var reduceMotion
    @State private var renaming = false
    @State private var draftTitle = ""
    /// The photo's zoom and where it is moved to (pinch and drag; after a read it goes to the words read, owner
    /// 2026-11-30: 「文字が小さい場合は拡大するとかしてちゃんとどこをスキャンしたのか見やすいように」).
    @State private var zoom: CGFloat = 1
    @State private var pan: CGSize = .zero
    @State private var pinchStart: CGFloat?
    @State private var panStart: CGSize?
    /// The photo's size on screen at zoom 1.
    @State private var stageSize: CGSize = .zero
    /// The learner moved or pinched the photo: it is no longer zoomed for them.
    @State private var handZoomed = false
    /// 「囲んで調べる」 is open, at this point of the page (its unit square).
    @State private var picking: PickFocus?

    struct PickFocus: Identifiable {
        let point: CGPoint
        var id: String { "\(point.x),\(point.y)" }
    }

    var body: some View {
        ZStack {
            MachineBackground()
            VStack(spacing: 0) {
                topBar
                photoStage
                    .padding(.horizontal, 20)
                    .padding(.top, 6)
                photoHint
                    .padding(.top, 8)
                progress
                    .padding(.top, 6)
                sheet
                    .padding(.top, 14)
            }
            if case .saved(let n) = model.phase { savedNotice(n) }
        }
        .fullScreenCover(item: $picking) { f in
            TextPickView(model: model, focus: f.point) { picking = nil }
        }
        .onAppear { model.start() }
        .onDisappear { model.cancel() }
        .alert(L("単語帳の名前"), isPresented: $renaming) {
            TextField(L("単語帳の名前"), text: $draftTitle)
            Button(L("キャンセル"), role: .cancel) {}
            Button(L("決定する")) {
                let t = draftTitle.trimmingCharacters(in: .whitespacesAndNewlines)
                if !t.isEmpty { model.bookTitle = String(t.prefix(40)); model.bookId = nil; model.titleChosen = true }
            }
        }
    }

    // MARK: Top

    private var topBar: some View {
        HStack {
            Button(action: onClose) {
                Image(systemName: "xmark")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 36, height: 36)
                    .background(.white.opacity(0.12), in: Circle())
            }
            .accessibilityLabel(L("閉じる"))
            .accessibilityIdentifier("textscan.close")
            Spacer()
            if zoom > 1.01 {
                // Up here, not on the photo: a button on its corner hid the words there (owner 2026-12-05).
                Button {
                    handZoomed = true
                    withAnimation(.spring(response: 0.4, dampingFraction: 0.86)) { zoom = 1; pan = .zero }
                } label: {
                    Label(L("全体を見る"), systemImage: "arrow.down.right.and.arrow.up.left")
                        .scaledFont(size: 13, weight: .semibold)
                        .foregroundStyle(.white)
                        .padding(.horizontal, 12)
                        .frame(height: 32)
                        .background(.white.opacity(0.12), in: Capsule())
                }
                .accessibilityIdentifier("textscan.fit")
                .transition(.opacity)
            }
        }
        .animation(.easeOut(duration: 0.2), value: zoom > 1.01)
        .padding(.horizontal, 16)
        .frame(height: 44)
    }

    // MARK: Photo, underlines and the running line

    private var photoStage: some View {
        let aspect = model.photo.size.width / max(1, model.photo.size.height)
        return Color.clear
            .aspectRatio(aspect, contentMode: .fit)
            .frame(maxHeight: 320)
            .overlay {
                photoContent
                    .scaleEffect(zoom)
                    .offset(pan)
                    .allowsHitTesting(false)
            }
            .onGeometryChange(for: CGSize.self) { $0.size } action: { stageSize = $0 }
            .clipShape(.rect(cornerRadius: 16, style: .continuous))
            // Only the photo's own frame takes touches (a zoomed photo's hidden part must not cover the buttons round it).
            .contentShape(.rect(cornerRadius: 16, style: .continuous))
            .gesture(pinch.simultaneously(with: drag))
            .onTapGesture(coordinateSpace: .local) { p in press(p) }
            .onChange(of: model.phase) { _, phase in
                if phase == .ready { zoomToWords() }
            }
            .accessibilityHidden(true)
    }

    /// A press on the photo (the stage's own points), read on the page as it is zoomed and moved: the page's unit square,
    /// and a finger's reach (about 14 pt on screen, whatever the zoom).
    private func press(_ p: CGPoint) {
        guard stageSize.width > 0, stageSize.height > 0 else { return }
        let c = CGPoint(x: (p.x - stageSize.width / 2 - pan.width) / zoom + stageSize.width / 2,
                        y: (p.y - stageSize.height / 2 - pan.height) / zoom + stageSize.height / 2)
        model.press(at: CGPoint(x: c.x / stageSize.width, y: c.y / stageSize.height),
                    radius: 14 / (stageSize.height * zoom))
    }

    /// Where the photo is looking (the middle of what shows, in the page's unit square): 「囲んで調べる」 opens there.
    private var visibleCentre: CGPoint {
        guard stageSize.width > 0, stageSize.height > 0 else { return CGPoint(x: 0.5, y: 0.5) }
        return CGPoint(x: 0.5 - pan.width / (stageSize.width * zoom), y: 0.5 - pan.height / (stageSize.height * zoom))
    }

    /// The photo with its marks, at zoom 1 (the stage scales and moves it).
    private var photoContent: some View {
        Image(uiImage: model.photo)
            .resizable()
            .scaledToFit()
            .overlay {
                GeometryReader { geo in
                    ZStack(alignment: .topLeading) {
                        UnderlineMarks(marks: marks, size: geo.size, zoom: zoom)
                        lookingMark(size: geo.size)
                        stopMark(size: geo.size)
                        if model.isReading, !reduceMotion { sweep(size: geo.size) }
                    }
                }
            }
    }

    /// Pinch the photo (1× to 4×).
    private var pinch: some Gesture {
        MagnifyGesture()
            .onChanged { v in
                let base = pinchStart ?? zoom
                if pinchStart == nil { pinchStart = zoom }
                handZoomed = true
                zoom = min(4, max(1, base * v.magnification))
                pan = clampedPan(pan)
            }
            .onEnded { _ in
                pinchStart = nil
                withAnimation(.spring(response: 0.3, dampingFraction: 0.86)) {
                    if zoom < 1.05 { zoom = 1 }
                    pan = clampedPan(pan)
                }
            }
    }

    /// Move a zoomed photo.
    private var drag: some Gesture {
        DragGesture(minimumDistance: 8)
            .onChanged { v in
                guard zoom > 1.01 else { return }
                let base = panStart ?? pan
                if panStart == nil { panStart = pan }
                handZoomed = true
                pan = clampedPan(CGSize(width: base.width + v.translation.width, height: base.height + v.translation.height))
            }
            .onEnded { _ in panStart = nil }
    }

    /// The photo never moves off its frame.
    private func clampedPan(_ p: CGSize) -> CGSize {
        let mx = stageSize.width * (zoom - 1) / 2
        let my = stageSize.height * (zoom - 1) / 2
        return CGSize(width: min(mx, max(-mx, p.width)), height: min(my, max(-my, p.height)))
    }

    /// After a read: the photo zooms to the words it found when they are small on it (a whole textbook page, its
    /// characters a few points high), so their underlines can be seen. Not once the learner has zoomed it themselves.
    private func zoomToWords() {
        guard !handZoomed, stageSize.width > 0 else { return }
        let rects = model.words.flatMap { model.page.lineBoxes(at: $0.at, length: $0.length) }
        guard let first = rects.first else { return }
        let u = rects.dropFirst().reduce(first) { $0.union($1) }
        let target = min(3, max(1, 0.86 / max(u.width, u.height, 0.01)))
        guard target > 1.15 else { return }
        let p = CGSize(width: (0.5 - u.midX) * stageSize.width * target, height: (0.5 - u.midY) * stageSize.height * target)
        withAnimation(reduceMotion ? nil : .spring(response: 0.6, dampingFraction: 0.88)) {
            zoom = target
            pan = clampedPan(p)
        }
    }

    /// The characters pressed or drawn round while their word is being read: a soft blue box round them.
    @ViewBuilder private func lookingMark(size: CGSize) -> some View {
        if let r = model.looking {
            let pad: CGFloat = 2 / zoom
            ForEach(Array(model.page.lineBoxes(at: r.lowerBound, length: r.count).enumerated()), id: \.offset) { _, b in
                RoundedRectangle(cornerRadius: 3 / zoom, style: .continuous)
                    .fill(Theme.primaryBright.opacity(0.22))
                    .overlay(RoundedRectangle(cornerRadius: 3 / zoom, style: .continuous).stroke(Theme.primaryBright, lineWidth: 1.2 / zoom))
                    .frame(width: b.width * size.width + pad * 2, height: b.height * size.height + pad * 2)
                    .position(x: b.midX * size.width, y: b.midY * size.height)
            }
            .allowsHitTesting(false)
        }
    }

    /// Under the photo: what a press does (or what the last press found), and 「囲んで調べる」 — the page full screen to
    /// draw round a word (owner 2026-12-05: 「ユーザーが自分で調べたい単語を囲った時にうまく囲めない」).
    private var photoHint: some View {
        HStack(spacing: 10) {
            Group {
                if let notice = model.tapNotice {
                    Text(notice)
                } else if model.looking != nil {
                    Text(L("調べています…"))
                } else if model.phase == .ready, !model.words.isEmpty {
                    Text(L("写真の字を押すと、その言葉も読めます"))
                } else {
                    Text(verbatim: " ")
                }
            }
            .scaledFont(size: 12, weight: .semibold)
            .foregroundStyle(.white.opacity(0.7))
            .lineLimit(2)
            .minimumScaleFactor(0.8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .animation(.easeOut(duration: 0.2), value: model.tapNotice)
            if model.phase == .ready, !model.noText {
                Button {
                    picking = PickFocus(point: visibleCentre)
                } label: {
                    Label(L("囲んで調べる"), systemImage: "lasso")
                        .scaledFont(size: 13, weight: .semibold)
                        .foregroundStyle(.white)
                        .padding(.horizontal, 12)
                        .frame(minHeight: 32)
                        .background(Theme.primary, in: Capsule())
                }
                .buttonStyle(PressableStyle(scale: 0.95))
                .accessibilityIdentifier("textscan.pick")
                .transition(.opacity)
            }
        }
        .padding(.horizontal, 20)
        .animation(.easeOut(duration: 0.2), value: model.phase == .ready)
    }

    /// One underline per line each word read covers (a word broken over two lines gets two), in the page's unit square.
    private var marks: [UnderlineMarks.Mark] {
        var out: [UnderlineMarks.Mark] = []
        for w in model.words {
            let on = model.picked.contains(w.headword)
            for (i, r) in model.page.lineBoxes(at: w.at, length: w.length).enumerated() {
                out.append(UnderlineMarks.Mark(id: "\(w.headword)-\(i)", rect: r, on: on))
            }
        }
        return out
    }

    @ViewBuilder private func stopMark(size: CGSize) -> some View {
        if let n = model.next, !model.isReading, let r = model.page.lineBoxes(at: max(0, n - 1), length: 1).first {
            stopLine(y: min(size.height - 1, r.maxY * size.height + 7), width: size.width)
        }
    }

    /// 「ここまで」: where this read stopped on the page (the next read starts after it).
    private func stopLine(y: CGFloat, width: CGFloat) -> some View {
        ZStack(alignment: .trailing) {
            Path { p in
                p.move(to: CGPoint(x: 0, y: 0))
                p.addLine(to: CGPoint(x: width, y: 0))
            }
            .stroke(Theme.gold, style: StrokeStyle(lineWidth: 1.5, dash: [5, 4]))
            .frame(width: width, height: 1.5)
            Text(L("ここまで"))
                .scaledFont(size: 10, weight: .bold)
                .foregroundStyle(Theme.toastInk)
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(Theme.gold, in: Capsule())
                .padding(.trailing, 6)
        }
        .frame(width: width)
        .position(x: width / 2, y: y)
    }

    /// The blue-white line, left to right over and over until the last word of this read has come (the Cibby video).
    private func sweep(size: CGSize) -> some View {
        TimelineView(.animation) { tl in
            let t = tl.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 1.4) / 1.4
            let eased = 0.5 - cos(t * .pi) / 2
            Rectangle()
                .fill(.white)
                .frame(width: 3, height: size.height)
                .shadow(color: Theme.primary.opacity(0.9), radius: 6)
                .shadow(color: Theme.primary.opacity(0.5), radius: 14)
                .position(x: eased * size.width, y: size.height / 2)
        }
        .allowsHitTesting(false)
    }

    /// How far this read is (the words come in up to 30).
    private var progress: some View {
        let shown = Double(model.readCount)
        return Capsule()
            .fill(.white.opacity(0.18))
            .frame(width: 140, height: 3)
            .overlay(alignment: .leading) {
                Capsule().fill(.white).frame(width: 140 * min(1, shown / 30), height: 3)
            }
            .opacity(model.isReading ? 1 : 0)
            .animation(.easeOut(duration: 0.25), value: model.readCount)
    }

    // MARK: The list

    private var sheet: some View {
        VStack(spacing: 0) {
            Capsule().fill(Theme.muted.opacity(0.3)).frame(width: 36, height: 5).padding(.top, 8)
            header
                .padding(.horizontal, 20)
                .padding(.top, 12)
                .padding(.bottom, 6)
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(model.words) { w in
                            row(w)
                                .id(w.id)
                                .transition(.move(edge: .bottom).combined(with: .opacity))
                            Divider().padding(.leading, 56)
                        }
                        tail.padding(.top, 10).padding(.bottom, 20)
                    }
                    .padding(.horizontal, 16)
                    .animation(reduceMotion ? nil : .spring(response: 0.32, dampingFraction: 0.86), value: model.words.count)
                }
                .onChange(of: model.words.count) { _, _ in
                    guard model.isReading, let last = model.words.last else { return }
                    withAnimation(.easeOut(duration: 0.2)) { proxy.scrollTo(last.id, anchor: .bottom) }
                }
            }
            footer
        }
        .background(Theme.card, in: UnevenRoundedRectangle(topLeadingRadius: 28, topTrailingRadius: 28, style: .continuous))
        .ignoresSafeArea(edges: .bottom)
    }

    private var header: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(model.isReading ? L("読み取っています…") : L("見つけた言葉"))
                .scaledFont(size: 20, weight: .bold)
                .foregroundStyle(Theme.foreground)
            Text("\(model.words.count)")
                .scaledFont(size: 15, weight: .semibold, monospacedDigit: true)
                .foregroundStyle(Theme.muted)
            Spacer()
            if !model.isReading, !model.words.isEmpty {
                Button(model.pickedCount > 0 ? L("選択を解除") : L("すべて選択")) { model.toggleAll() }
                    .scaledFont(size: 15, weight: .semibold)
                    .foregroundStyle(Theme.primaryInk)
                    .accessibilityIdentifier("textscan.all")
            }
        }
    }

    private func row(_ w: PageWord) -> some View {
        let on = model.picked.contains(w.headword)
        let tag: String? = model.isOwned(w) ? L("図鑑にある") : (w.isName ? L("名前") : nil)
        return HStack(spacing: 12) {
            Image(systemName: on ? "checkmark.circle.fill" : "circle")
                .font(.system(size: 22, weight: .regular))
                .foregroundStyle(on ? Theme.primary : Theme.muted.opacity(0.45))
                .frame(width: 28)
            if let no = w.number {
                // The textbook's own number (「01」), as printed (owner 2026-11-30: 「単語帳のナンバーとともに」).
                Text(verbatim: no)
                    .scaledFont(size: 12, weight: .bold, monospacedDigit: true)
                    .foregroundStyle(Theme.muted)
                    .frame(minWidth: 24)
                    .padding(.vertical, 2)
                    .background(Theme.surface2, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            }
            ZhuyinWordView(headword: w.headword, zhuyin: w.zhuyin, size: 22, pinyin: w.pinyin, language: "zh-TW")
                .opacity(on ? 1 : 0.5)
            Spacer(minLength: 8)
            VStack(alignment: .trailing, spacing: 3) {
                if let tag {
                    Text(tag)
                        .scaledFont(size: 11, weight: .bold)
                        .foregroundStyle(Theme.muted)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Theme.surface2, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                }
                Text(ReaderLanguage.shown(w.meaning, source: w.headword))
                    .scaledFont(size: 14, weight: .regular)
                    .foregroundStyle(Theme.muted)
                    .multilineTextAlignment(.trailing)
                    .lineLimit(2)
            }
            .opacity(on ? 1 : 0.6)
            Button {
                SoundService.shared.speak(w.headword)
            } label: {
                Image(systemName: "speaker.wave.2.fill")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(Theme.primary)
                    .frame(width: 34, height: 34)
                    .background(Theme.inset, in: Circle())
            }
            .buttonStyle(PressableStyle(scale: 0.9))
            .accessibilityLabel(L("発音"))
        }
        .padding(.vertical, 9)
        .contentShape(Rectangle())
        .onTapGesture { model.toggle(w) }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(on ? [.isSelected, .isButton] : .isButton)
    }

    @ViewBuilder
    private var tail: some View {
        if model.noText {
            VStack(spacing: 10) {
                Text(L("文字が見つかりませんでした"))
                    .scaledFont(size: 17, weight: .semibold)
                    .foregroundStyle(Theme.foreground)
                Text(L("物を撮る時は「写真」に切り替えてください。"))
                    .scaledFont(size: 14)
                    .foregroundStyle(Theme.muted)
                    .multilineTextAlignment(.center)
                Button(L("写真に切り替える"), action: onSwitchToPhoto)
                    .buttonStyle(.borderedProminent)
                    .accessibilityIdentifier("textscan.toPhoto")
            }
            .padding(.top, 24)
        } else if case .failed(let message) = model.phase {
            VStack(spacing: 10) {
                Text(message).scaledFont(size: 14).foregroundStyle(Theme.muted).multilineTextAlignment(.center)
                Button(L("もう一度")) { model.retry() }.buttonStyle(.bordered)
            }
            .padding(.top, 20)
        } else if model.limitReached {
            VStack(alignment: .leading, spacing: 6) {
                Text(L("今日読める60語を読みました"))
                    .scaledFont(size: 15, weight: .bold)
                    .foregroundStyle(Theme.foreground)
                Text(L("続きは明日、また読めます。"))
                    .scaledFont(size: 13)
                    .foregroundStyle(Theme.muted)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(14)
            .background(Theme.surface2, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        } else if !model.isReading {
            if model.stoppedEarly {
                Button(L("もう一度")) { model.retry() }.buttonStyle(.bordered)
            } else if model.next != nil {
                Button { model.readMore() } label: {
                    Text(L("続きを読む"))
                        .scaledFont(size: 16, weight: .semibold)
                        .foregroundStyle(Theme.primaryInk)
                        .frame(maxWidth: .infinity, minHeight: 48)
                        .background(Theme.inset, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
                .accessibilityIdentifier("textscan.more")
            } else if model.isList, !model.examplesRead {
                // A vocabulary list: its headwords came first; the words of its example sentences on request.
                Button { model.readExamples() } label: {
                    Text(L("例文の言葉も読む"))
                        .scaledFont(size: 16, weight: .semibold)
                        .foregroundStyle(Theme.primaryInk)
                        .frame(maxWidth: .infinity, minHeight: 48)
                        .background(Theme.inset, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
                .accessibilityIdentifier("textscan.examples")
            } else if !model.words.isEmpty {
                Text(L("この写真の言葉は、全部読みました"))
                    .scaledFont(size: 13)
                    .foregroundStyle(Theme.muted)
            }
        }
    }

    // MARK: Destination and the add button

    private var footer: some View {
        VStack(spacing: 10) {
            Menu {
                Button(L("新しい単語帳「\(model.bookTitle)」")) { model.bookId = nil }
                Button(L("名前を変える")) {
                    draftTitle = model.bookTitle
                    renaming = true
                }
                if !model.books.isEmpty {
                    Divider()
                    ForEach(model.books) { b in
                        Button(L("「\(b.title)」に入れる（\(b.count)語）")) { model.bookId = b.id }
                    }
                }
            } label: {
                HStack {
                    Text(L("保存先")).scaledFont(size: 14).foregroundStyle(Theme.muted)
                    Spacer()
                    Text(model.bookId == nil ? L("新しい単語帳「\(model.bookTitle)」") : model.destinationName)
                        .scaledFont(size: 14, weight: .semibold)
                        .foregroundStyle(Theme.foreground)
                        .lineLimit(1)
                    Image(systemName: "chevron.up.chevron.down").font(.system(size: 11, weight: .semibold)).foregroundStyle(Theme.muted)
                }
            }
            .disabled(model.isReading || model.phase == .saving)
            if let notice = model.failureNotice, model.phase == .ready {
                Text(notice).scaledFont(size: 13).foregroundStyle(Theme.destructive).frame(maxWidth: .infinity, alignment: .leading)
            }
            Button {
                Task { if await model.add() { closeSoon() } }
            } label: {
                Group {
                    if model.phase == .saving {
                        ProgressView().tint(.white)
                    } else {
                        Text(addLabel)
                    }
                }
                .scaledFont(size: 17, weight: .semibold)
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity, minHeight: 52)
                .background(canAdd ? Theme.primary : Theme.muted.opacity(0.35),
                            in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            }
            .disabled(!canAdd)
            .accessibilityIdentifier("textscan.add")
        }
        .padding(.horizontal, 20)
        .padding(.top, 10)
        .padding(.bottom, 30)
        .background(Theme.card)
    }

    private var canAdd: Bool { model.phase == .ready && model.pickedCount > 0 }

    private var addLabel: String {
        if model.isReading { return L("読み取っています…") }
        return model.pickedCount > 0 ? L("\(model.pickedCount)語を単語帳に追加") : L("追加する語を選んでください")
    }

    private func savedNotice(_ n: Int) -> some View {
        VStack(spacing: 10) {
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 44, weight: .semibold))
                .foregroundStyle(Theme.primary)
            Text(L("\(n)語を単語帳に追加しました"))
                .scaledFont(size: 17, weight: .semibold)
                .foregroundStyle(Theme.foreground)
        }
        .padding(.horizontal, 28)
        .padding(.vertical, 22)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .transition(.scale(scale: 0.9).combined(with: .opacity))
    }

    private func closeSoon() {
        Task {
            try? await Task.sleep(for: .milliseconds(1300))
            if let saved = model.saved { onSaved(saved.bookId, saved.stickerIds) } else { onClose() }
        }
    }
}

/// The underlines under the words read (A 下線, owner 2026-11-29: marks never overlap the next word). Its own view: written
/// inline, the nested loops were more than the compiler could type-check in time.
///
/// Owner 2026-12-05 (「青い線が太くて、正確じゃないから、単語の下が囲むように、正確にもっときっちりとした下線」): the
/// boxes are fitted to the characters' ink (`PageText.fitted`), and the line runs the word's exact width just under its
/// characters — thin, its thickness and gap kept about the same on screen at any zoom (at most 2.2 pt and 3 pt).
struct UnderlineMarks: View {
    struct Mark: Identifiable {
        let id: String
        let rect: CGRect
        let on: Bool
    }

    let marks: [Mark]
    let size: CGSize
    /// The photo's zoom: the line is drawn thinner in the photo so it keeps its size on screen.
    var zoom: CGFloat = 1

    var body: some View {
        ZStack(alignment: .topLeading) {
            ForEach(marks) { m in
                line(m)
            }
        }
        .frame(width: size.width, height: size.height, alignment: .topLeading)
    }

    /// The line's thickness and its gap under the characters, on screen, for characters `height` points high there.
    static func metrics(characterHeight height: CGFloat) -> (thickness: CGFloat, gap: CGFloat) {
        (min(2.2, max(1.2, height * 0.09)), min(3, max(1, height * 0.12)))
    }

    private func line(_ m: Mark) -> some View {
        let z: CGFloat = max(zoom, 0.01)
        let (thickOnScreen, gapOnScreen) = Self.metrics(characterHeight: m.rect.height * size.height * z)
        let thick: CGFloat = thickOnScreen / z
        let width: CGFloat = max(2, m.rect.width * size.width)
        let x: CGFloat = m.rect.midX * size.width
        let y: CGFloat = min(size.height - thick / 2, m.rect.maxY * size.height + gapOnScreen / z + thick / 2)
        return Capsule()
            .fill(Theme.primaryBright.opacity(m.on ? 1 : 0.4))
            .frame(width: width, height: thick)
            .position(x: x, y: y)
            .transition(.scale(scale: 0.01, anchor: .leading).combined(with: .opacity))
    }
}
