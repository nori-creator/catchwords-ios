import SwiftUI

/// 文字で撮る単語帳 (owner 2026-11-28〜29, the decided design https://claude.ai/artifact/Mmh4aFcpzAKNb774DV2XM5 and its
/// later choices): the photo small at the top, a blue-white line running over it from left to right until every word has
/// come, each word read marked by an underline (A 下線 — marks never overlap), and the words added below the photo one
/// by one as they arrive: the characters with their reading as the app writes it, the meaning, a speaker. All are ticked
/// at first except words already in the dex; 「n語を単語帳に追加」 adds them in one go.
struct TextScanView: View {
    @State var model: TextScanModel
    /// Back to the camera (✕).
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
                progress
                    .padding(.top, 8)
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
            TextPickView(model: model, focus: f.point) { picking = nil }
        }
        .onAppear { model.start() }
        .onDisappear { model.cancel() }
        .alert(L("単語帳の名前"), isPresented: $renaming) {
            TextField(L("単語帳の名前"), text: $draftTitle)
            Button(L("キャンセル"), role: .cancel) {}
            Button(L("決定する")) {
                let t = draftTitle.trimmingCharacters(in: .whitespacesAndNewlines)
                if !t.isEmpty { model.bookTitle = String(t.prefix(40)); model.titleChosen = true; model.choose(bookId: nil) }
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
            if model.phase == .ready, !model.noText {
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
        .animation(.easeOut(duration: 0.2), value: model.phase == .ready)
        .padding(.horizontal, 16)
        .frame(height: 44)
    }

    // MARK: Photo, underlines and the running line

    /// The photo, taller now that nothing sits under it (owner 2026-12-06: 「その分画像を大きくして」). What a press found (or
    /// that a word is being read) shows for a moment on its bottom edge.
    private var photoStage: some View {
        let aspect = model.photo.size.width / max(1, model.photo.size.height)
        return Color.clear
            .aspectRatio(aspect, contentMode: .fit)
            .frame(maxHeight: 362)
            .overlay {
                PageStage(photo: model.photo, page: model.page, marks: marks, looking: model.looking,
                          stop: model.isReading ? nil : model.next, reading: model.isReading, focus: focus,
                          handle: stage) { point, radius in
                    model.press(at: point, radius: radius)
                }
            }
            .clipShape(.rect(cornerRadius: 16, style: .continuous))
            .overlay(alignment: .bottom) { pressNotice.padding(.bottom, 10) }
            .onChange(of: model.phase) { _, phase in
                if phase == .ready { zoomToWords() }
            }
            .onAppear { if model.phase == .ready { zoomToWords() } }
            .accessibilityHidden(true)
    }

    /// After a read: the photo zooms to the words it found when they are small on it (a whole textbook page, its
    /// characters a few points high), so their underlines can be seen. Not once the learner has zoomed it themselves.
    private func zoomToWords() {
        let rects = model.words.flatMap { model.page.lineBoxes(at: $0.at, length: $0.length) }
        guard let first = rects.first else { return }
        let u = rects.dropFirst().reduce(first) { $0.union($1) }
        let target = min(3, max(1, 0.86 / max(u.width, u.height, 0.01)))
        guard target > 1.15 else { return }
        focus = PageStage.FocusRequest(id: (focus?.id ?? 0) + 1, rect: u, zoom: target)
    }

    /// What the last press found, or that its word is being read (in place of the line that stood under the photo).
    @ViewBuilder private var pressNotice: some View {
        let text: String? = model.tapNotice ?? (model.looking != nil ? L("調べています…") : nil)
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
                Button(L("新しい単語帳「\(model.bookTitle)」")) { model.choose(bookId: nil) }
                Button(L("名前を変える")) {
                    draftTitle = model.bookTitle
                    renaming = true
                }
                if !model.books.isEmpty {
                    Divider()
                    ForEach(model.books) { b in
                        Button(L("「\(b.title)」に入れる（\(b.count)語）")) { model.choose(bookId: b.id) }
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
                Task { await add() }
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

    /// The words go into their book with a burst (owner 2026-12-06: 「単語帳に追加しましたっていう何かエフェクトアニメーション
    /// や音声が欲しい」), then the camera is back in 文字 for the next page.
    private func add() async {
        let words = model.words.filter { model.picked.contains($0.headword) }.map(\.headword)
        let title = model.destinationName
        guard await model.add(), let saved = model.saved else { return }
        withAnimation(.easeOut(duration: 0.2)) {
            added = BookAddedBurst.Added(bookId: saved.bookId, title: title, words: words, stickerIds: saved.stickerIds)
        }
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
