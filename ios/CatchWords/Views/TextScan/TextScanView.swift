import SwiftUI

/// 文字で撮る単語帳 (owner 2026-11-28〜29, the decided design https://claude.ai/artifact/Mmh4aFcpzAKNb774DV2XM5 and its
/// later choices): the photo small at the top, each word read marked by an underline (A 下線 — marks never overlap), and
/// the words added below the photo one by one as they arrive: the characters with their reading as the app writes it, the
/// meaning, a speaker. All are ticked at first except words already in the dex; 「n語を単語帳に追加」 adds them in one go.
///
/// 連続スキャン (owner 2026-12-06, 案 X): every page the camera took in one go (`TextScanSession`) — a strip of the pages
/// over the photo, the list in a part per page, the page being read shown (its band, 帯, running down it as its words
/// come). All the chosen words go into one book, the first page's.
struct TextScanView: View {
    let session: TextScanSession
    /// Back to the camera (✕); the pages stay, still being read.
    let onClose: () -> Void
    /// 「写真に切り替える」 for a photo with no characters (taken in 文字 mode by mistake).
    let onSwitchToPhoto: () -> Void
    /// The words were added (and their burst is over): the book they went into, its name and the words' stickers. The
    /// camera stays in 文字 for the next page (owner 2026-12-06: 「単語帳に毎回移動してるけど、続けて取れるように…
    /// 文字モードで続けて撮れるように保持しといて」).
    var onSaved: (_ bookId: String, _ title: String, _ stickerIds: [String]) -> Void = { _, _, _ in }

    @Environment(\.appReduceMotion) private var reduceMotion
    @State private var renaming = false
    @State private var draftTitle = ""
    /// The photo (a scroll view: pinch where the fingers are, move to any corner — `PageStage`). After a read it zooms to
    /// the words read when they are small (owner 2026-11-30: 「文字が小さい場合は拡大するとかしてちゃんとどこをスキャンした
    /// のか見やすいように」), unless the learner moved it.
    @State private var stage = PageStageHandle()
    @State private var focus: PageStage.FocusRequest?
    /// 「囲んで調べる」 is open, at this point of the page (its unit square).
    @State private var picking: PickFocus?
    /// 「n語を単語帳に追加」 went through: the words fly into the book (`BookAddedBurst`), then back to the camera.
    @State private var added: BookAddedBurst.Added?
    /// When the learner chose a page in the strip: the photo stops following the page being read for a while.
    @State private var chosenAt: Date?

    struct PickFocus: Identifiable {
        let point: CGPoint
        var id: String { "\(point.x),\(point.y)" }
    }

    /// The page on show.
    private var page: TextScanModel? { session.selected }
    private var many: Bool { session.pages.count > 1 }

    var body: some View {
        ZStack {
            MachineBackground()
            VStack(spacing: 0) {
                topBar
                if many {
                    pageStrip.padding(.bottom, 8)
                }
                if let page {
                    photoStage(page)
                        .id(page.id)
                        .padding(.horizontal, 20)
                        .padding(.top, many ? 0 : 6)
                    progress(page).padding(.top, 8)
                } else {
                    Spacer(minLength: 0).frame(maxHeight: 120)
                }
                sheet
                    .padding(.top, 12)
            }
            if let added {
                BookAddedBurst(added: added) {
                    onSaved(added.bookId, added.title, added.stickerIds)
                }
                .transition(.opacity)
            }
        }
        .fullScreenCover(item: $picking) { f in
            if let page {
                TextPickView(model: page, focus: f.point) { picking = nil }
            }
        }
        // The page being read is shown, unless the learner chose another a moment ago.
        .onChange(of: session.reading?.id) { _, id in
            guard let id, chosenAt.map({ Date().timeIntervalSince($0) > 6 }) ?? true else { return }
            withAnimation(.easeOut(duration: 0.25)) { session.selectedId = id }
        }
        .alert(L("単語帳の名前"), isPresented: $renaming) {
            TextField(L("単語帳の名前"), text: $draftTitle)
            Button(L("キャンセル"), role: .cancel) {}
            Button(L("決定する")) {
                let t = draftTitle.trimmingCharacters(in: .whitespacesAndNewlines)
                if !t.isEmpty, let lead = session.lead {
                    lead.bookTitle = String(t.prefix(40))
                    lead.titleChosen = true
                    lead.choose(bookId: nil)
                }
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
            // 「囲んで調べる」 up here, where 「全体を見る」 was (owner 2026-12-06: 「全体を見るボタンいらないから、右上に置いて
            // ほしい」 — under the photo it stood out; a pinch shows the whole page again).
            if let page, page.phase == .ready, !page.noText {
                Button {
                    picking = PickFocus(point: stage.visibleCentre)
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
        .animation(.easeOut(duration: 0.2), value: page?.phase == .ready)
        .padding(.horizontal, 16)
        .frame(height: 44)
    }

    /// The pages taken, small, in the order they were taken: the one on show ringed in blue, the one being read with a
    /// spinner, the ones waiting dimmed, each with its count of words. A press shows it; holding offers to leave it out.
    private var pageStrip: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
                    ForEach(Array(session.pages.enumerated()), id: \.element.id) { i, p in
                        pageThumb(p, number: i + 1)
                            .id(p.id)
                    }
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 2)
            }
            .onChange(of: page?.id) { _, id in
                guard let id else { return }
                withAnimation(.easeOut(duration: 0.25)) { proxy.scrollTo(id, anchor: .center) }
            }
        }
        .frame(height: 66)
    }

    private func pageThumb(_ p: TextScanModel, number: Int) -> some View {
        let on = p.id == page?.id
        return Button {
            chosenAt = Date()
            Haptics.selection()
            withAnimation(.easeOut(duration: 0.22)) { session.selectedId = p.id }
        } label: {
            PageThumb(image: p.thumb)
                .frame(width: 44, height: 58)
                .clipShape(.rect(cornerRadius: 8, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .stroke(on ? Theme.primaryBright : .white.opacity(0.18), lineWidth: on ? 2.5 : 1)
                }
                .overlay {
                    if p.phase == .reading {
                        ProgressView().tint(.white).controlSize(.small)
                            .frame(width: 24, height: 24)
                            .background(.black.opacity(0.45), in: Circle())
                    }
                }
                .overlay(alignment: .bottomTrailing) {
                    Text(verbatim: p.phase == .waiting ? "\(number)" : "\(p.words.count)")
                        .scaledFont(size: 10, weight: .bold, monospacedDigit: true)
                        .foregroundStyle(.white)
                        .padding(.horizontal, 5)
                        .frame(minWidth: 18, minHeight: 16)
                        .background(p.phase == .waiting ? Color.black.opacity(0.55) : Theme.primary, in: Capsule())
                        .offset(x: 5, y: 4)
                }
                .opacity(p.phase == .waiting ? 0.55 : 1)
                .scaleEffect(on ? 1 : 0.94)
        }
        .buttonStyle(PressableStyle(scale: 0.92))
        .contextMenu {
            Button(role: .destructive) {
                withAnimation(.easeOut(duration: 0.25)) { session.remove(p) }
            } label: {
                Label(L("この頁を外す"), systemImage: "minus.circle")
            }
        }
        .accessibilityLabel(L("\(number)頁目"))
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    // MARK: Photo, underlines and the band

    /// The photo, taller now that nothing sits under it (owner 2026-12-06: 「その分画像を大きくして」). What a press found (or
    /// that a word is being read) shows for a moment on its bottom edge.
    private func photoStage(_ page: TextScanModel) -> some View {
        let aspect = page.photo.size.width / max(1, page.photo.size.height)
        return Color.clear
            .aspectRatio(aspect, contentMode: .fit)
            .frame(maxHeight: many ? 320 : 362)
            .overlay {
                PageStage(photo: page.photo, page: page.page, marks: marks(page), looking: page.looking,
                          stop: page.isReading ? nil : page.next, reading: page.isReading, focus: focus,
                          handle: stage, band: band(page), vertical: page.page.readsDown) { point, radius in
                    page.press(at: point, radius: radius)
                }
            }
            .clipShape(.rect(cornerRadius: 16, style: .continuous))
            .overlay(alignment: .bottom) { pressNotice(page).padding(.bottom, 10) }
            .overlay {
                if page.phase == .waiting {
                    Text(L("順番を待っています"))
                        .scaledFont(size: 13, weight: .semibold)
                        .foregroundStyle(.white)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(.black.opacity(0.55), in: Capsule())
                        .allowsHitTesting(false)
                }
            }
            .onChange(of: page.phase) { _, phase in
                if phase == .ready { zoomToWords(page) }
            }
            .onAppear {
                focus = nil
                if page.phase == .ready { zoomToWords(page) }
            }
            .accessibilityHidden(true)
    }

    /// The band's place: under the line of the last word that came (left of its column on a page written downwards).
    private func band(_ page: TextScanModel) -> CGFloat? {
        guard page.isReading, let w = page.lastWord, let box = page.page.lineBoxes(at: w.at, length: w.length).last else { return nil }
        return page.page.readsDown ? box.minX : box.maxY
    }

    /// After a read: the photo zooms to the words it found when they are small on it (a whole textbook page, its
    /// characters a few points high), so their underlines can be seen. Not once the learner has zoomed it themselves.
    private func zoomToWords(_ page: TextScanModel) {
        let rects = page.words.flatMap { page.page.lineBoxes(at: $0.at, length: $0.length) }
        guard let first = rects.first else { return }
        let u = rects.dropFirst().reduce(first) { $0.union($1) }
        let target = min(3, max(1, 0.86 / max(u.width, u.height, 0.01)))
        guard target > 1.15 else { return }
        focus = PageStage.FocusRequest(id: (focus?.id ?? 0) + 1, rect: u, zoom: target)
    }

    /// What the last press found, or that its word is being read (in place of the line that stood under the photo).
    @ViewBuilder private func pressNotice(_ page: TextScanModel) -> some View {
        let text: String? = page.tapNotice ?? (page.looking != nil ? L("調べています…") : nil)
        if let text {
            Text(text)
                .scaledFont(size: 12, weight: .semibold)
                .foregroundStyle(.white)
                .lineLimit(2)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(.black.opacity(0.62), in: Capsule())
                .padding(.horizontal, 12)
                .transition(.opacity)
                .allowsHitTesting(false)
        }
    }

    /// One underline per line each word read covers (a word broken over two lines gets two), in the page's unit square.
    private func marks(_ page: TextScanModel) -> [UnderlineMarks.Mark] {
        var out: [UnderlineMarks.Mark] = []
        for w in page.words {
            let on = page.picked.contains(w.headword)
            for (i, r) in page.page.lineBoxes(at: w.at, length: w.length).enumerated() {
                out.append(UnderlineMarks.Mark(id: "\(w.headword)-\(i)", rect: r, on: on))
            }
        }
        return out
    }

    /// How far this page's read is (the words come in up to 30).
    private func progress(_ page: TextScanModel) -> some View {
        let shown = Double(page.readCount)
        return Capsule()
            .fill(.white.opacity(0.18))
            .frame(width: 140, height: 3)
            .overlay(alignment: .leading) {
                Capsule().fill(.white).frame(width: 140 * min(1, shown / 30), height: 3)
            }
            .opacity(page.isReading ? 1 : 0)
            .animation(.easeOut(duration: 0.25), value: page.readCount)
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
                        if session.pages.isEmpty { emptyState }
                        ForEach(Array(session.pages.enumerated()), id: \.element.id) { i, p in
                            if many {
                                sectionHeader(p, number: i + 1)
                                    .padding(.top, i == 0 ? 2 : 16)
                            }
                            ForEach(p.words) { w in
                                row(w, page: p)
                                    .id(rowId(p, w))
                                    .transition(.move(edge: .bottom).combined(with: .opacity))
                                Divider().padding(.leading, 56)
                            }
                            tail(p).padding(.top, 10).padding(.bottom, many ? 4 : 20)
                        }
                        Color.clear.frame(height: many ? 16 : 0)
                    }
                    .padding(.horizontal, 16)
                    .animation(reduceMotion ? nil : .spring(response: 0.32, dampingFraction: 0.86), value: session.found)
                }
                .onChange(of: session.found) { _, _ in
                    guard let r = session.reading, r.id == page?.id, let w = r.lastWord else { return }
                    withAnimation(.easeOut(duration: 0.2)) { proxy.scrollTo(rowId(r, w), anchor: .bottom) }
                }
            }
            footer
        }
        .background(Theme.card, in: UnevenRoundedRectangle(topLeadingRadius: 28, topTrailingRadius: 28, style: .continuous))
        .ignoresSafeArea(edges: .bottom)
    }

    private func rowId(_ p: TextScanModel, _ w: PageWord) -> String { "\(p.id.uuidString)-\(w.headword)" }

    private var header: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(session.isReading ? L("読み取っています…") : L("見つけた言葉"))
                .scaledFont(size: 20, weight: .bold)
                .foregroundStyle(Theme.foreground)
            Text("\(session.found)")
                .scaledFont(size: 15, weight: .semibold, monospacedDigit: true)
                .foregroundStyle(Theme.muted)
                .contentTransition(.numericText())
                .animation(.snappy(duration: 0.2), value: session.found)
            Spacer()
            if !session.isReading, session.found > 0 {
                Button(session.pickedCount > 0 ? L("選択を解除") : L("すべて選択")) { session.toggleAll() }
                    .scaledFont(size: 15, weight: .semibold)
                    .foregroundStyle(Theme.primaryInk)
                    .accessibilityIdentifier("textscan.all")
            }
        }
    }

    /// 「2頁目」 over its words: the page small, and how far it is.
    private func sectionHeader(_ p: TextScanModel, number: Int) -> some View {
        let state: String = switch p.phase {
        case .waiting: L("順番を待っています")
        case .reading: L("読み取っています…")
        default: L("\(p.words.count)語")
        }
        return Button {
            chosenAt = Date()
            withAnimation(.easeOut(duration: 0.22)) { session.selectedId = p.id }
        } label: {
            HStack(spacing: 10) {
                PageThumb(image: p.thumb)
                    .frame(width: 24, height: 32)
                    .clipShape(.rect(cornerRadius: 5, style: .continuous))
                Text(L("\(number)頁目"))
                    .scaledFont(size: 15, weight: .bold)
                    .foregroundStyle(Theme.foreground)
                Text(state)
                    .scaledFont(size: 13, weight: .medium)
                    .foregroundStyle(Theme.muted)
                Spacer()
                if p.id == page?.id {
                    Image(systemName: "eye.fill")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Theme.primary)
                }
            }
            .padding(.horizontal, 4)
            .padding(.vertical, 6)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func row(_ w: PageWord, page p: TextScanModel) -> some View {
        let on = p.picked.contains(w.headword)
        let tag: String? = p.isOwned(w) ? L("図鑑にある") : (w.isName ? L("名前") : nil)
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
        .background {
            // The word that just came shines once (a light band passing over its row).
            if p.isReading, p.lastWord?.headword == w.headword, !reduceMotion { RowSheen() }
        }
        .contentShape(Rectangle())
        .onTapGesture { p.toggle(w) }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(on ? [.isSelected, .isButton] : .isButton)
    }

    /// No page left (the last one had no characters, or was left out).
    private var emptyState: some View {
        VStack(spacing: 10) {
            Text(session.lastNoText ? L("文字が見つかりませんでした") : L("頁がありません"))
                .scaledFont(size: 17, weight: .semibold)
                .foregroundStyle(Theme.foreground)
            if session.lastNoText {
                Text(L("物を撮る時は「写真」に切り替えてください。"))
                    .scaledFont(size: 14)
                    .foregroundStyle(Theme.muted)
                    .multilineTextAlignment(.center)
                Button(L("写真に切り替える"), action: onSwitchToPhoto)
                    .buttonStyle(.borderedProminent)
                    .accessibilityIdentifier("textscan.toPhoto")
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 24)
    }

    @ViewBuilder
    private func tail(_ model: TextScanModel) -> some View {
        if case .failed(let message) = model.phase {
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
        } else if model.phase == .ready {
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
            } else if !model.words.isEmpty, !many {
                Text(L("この写真の言葉は、全部読みました"))
                    .scaledFont(size: 13)
                    .foregroundStyle(Theme.muted)
            }
        }
    }

    // MARK: Destination and the add button

    private var footer: some View {
        VStack(spacing: 10) {
            if let lead = session.lead {
                Menu {
                    Button(L("新しい単語帳「\(lead.bookTitle)」")) { lead.choose(bookId: nil) }
                    Button(L("名前を変える")) {
                        draftTitle = lead.bookTitle
                        renaming = true
                    }
                    if !lead.books.isEmpty {
                        Divider()
                        ForEach(lead.books) { b in
                            Button(L("「\(b.title)」に入れる（\(b.count)語）")) { lead.choose(bookId: b.id) }
                        }
                    }
                } label: {
                    HStack {
                        Text(L("保存先")).scaledFont(size: 14).foregroundStyle(Theme.muted)
                        Spacer()
                        Text(lead.bookId == nil ? L("新しい単語帳「\(lead.bookTitle)」") : lead.destinationName)
                            .scaledFont(size: 14, weight: .semibold)
                            .foregroundStyle(Theme.foreground)
                            .lineLimit(1)
                        Image(systemName: "chevron.up.chevron.down").font(.system(size: 11, weight: .semibold)).foregroundStyle(Theme.muted)
                    }
                }
                .disabled(session.saving)
            }
            if let notice = session.failureNotice, !session.saving {
                Text(notice).scaledFont(size: 13).foregroundStyle(Theme.destructive).frame(maxWidth: .infinity, alignment: .leading)
            }
            Button {
                Task { await add() }
            } label: {
                Group {
                    if session.saving {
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

    private var canAdd: Bool { !session.isReading && !session.saving && session.pickedCount > 0 }

    private var addLabel: String {
        if session.isReading { return L("読み取っています…") }
        return session.pickedCount > 0 ? L("\(session.pickedCount)語を単語帳に追加") : L("追加する語を選んでください")
    }

    /// The words go into their book with a burst (owner 2026-12-06: 「単語帳に追加しましたっていう何かエフェクトアニメーション
    /// や音声が欲しい」), then the camera is back in 文字 for the next page.
    private func add() async {
        guard let saved = await session.addAll() else { return }
        withAnimation(.easeOut(duration: 0.2)) {
            added = BookAddedBurst.Added(bookId: saved.bookId, title: saved.title, words: saved.words, stickerIds: saved.stickerIds)
        }
    }
}

/// The row of the word that just came: a light blue tint that fades (0.6 s) — no gradient, no glow.
private struct RowSheen: View {
    @State private var shown = 1.0

    var body: some View {
        RoundedRectangle(cornerRadius: 10, style: .continuous)
            .fill(Theme.primaryBright.opacity(0.14 * shown))
            .padding(.horizontal, -6)
            .allowsHitTesting(false)
            .onAppear { withAnimation(.easeOut(duration: 0.6)) { shown = 0 } }
    }
}

/// The underlines under the words read (A 下線, owner 2026-11-29: marks never overlap the next word), drawn by the photo
/// (`PageStage`) and 囲んで調べる (`PagePickView`).
///
/// Owner 2026-12-05 (「青い線が太くて、正確じゃないから、単語の下が囲むように、正確にもっときっちりとした下線」): the
/// boxes are fitted to the characters' ink (`PageText.fitted`), and the line runs the word's exact width just under its
/// characters — thin, its thickness and gap kept about the same on screen at any zoom (at most 2.2 pt and 3 pt).
enum UnderlineMarks {
    struct Mark: Identifiable {
        let id: String
        let rect: CGRect
        let on: Bool
    }

    /// The line's thickness and its gap under the characters, on screen, for characters `height` points high there.
    static func metrics(characterHeight height: CGFloat) -> (thickness: CGFloat, gap: CGFloat) {
        (min(2.2, max(1.2, height * 0.09)), min(3, max(1, height * 0.12)))
    }
}

extension PageText {
    /// The page is written top to bottom, right to left (most characters that follow each other in the text stand one
    /// under the other): the band runs from its right.
    var readsDown: Bool {
        var down = 0, across = 0
        var prev: CGRect?
        for b in boxes {
            defer { prev = b }
            guard let p = prev, p != b else { continue }
            let dx = abs(b.midX - p.midX), dy = abs(b.midY - p.midY)
            // Only neighbours on the same line or column (a line break jumps far).
            guard dx < max(b.width, b.height) * 2.5, dy < max(b.width, b.height) * 2.5 else { continue }
            if dy > dx { down += 1 } else { across += 1 }
        }
        return down > across * 2 && down >= 8
    }
}
