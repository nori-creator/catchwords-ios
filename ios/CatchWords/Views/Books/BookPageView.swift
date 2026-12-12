import PhotosUI
import SwiftUI

/// One wordbook opened from the shelf: its cover, title and how its words stand, its review and 聽寫の練習, and its words
/// (each opens the word page, whose explanation fills in after the words were added — owner 2026-11-28).
struct BookPageView: View {
    let bookId: String
    /// The book was deleted: back to the shelf.
    let onDeleted: () -> Void

    @Environment(BookStore.self) private var store
    @Environment(DexStore.self) private var dex
    @Environment(AppRouter.self) private var router
    @Environment(ProfileStore.self) private var profile
    @State private var quiz: BookQuizModel?
    /// The developer's review of this book: every question a chunk (owner 2026-12-10).
    @State private var deep: StudyReviewModel?
    @State private var renaming = false
    @State private var newTitle = ""
    @State private var confirmDelete = false
    @State private var shooting = false
    @State private var picking = false
    @State private var pickedItem: PhotosPickerItem?
    /// A photo chosen for the cover, to cut the cover out of (`CoverCropView`).
    @State private var cropping: CoverPhotoBox?
    @State private var choosingColor = false
    @State private var coverBusy = false
    /// The word picture opened from a row's menu (「絵を見る」).
    @State private var shownPicture: WordPictures.Picture?
    /// 「ほかの単語帳にまとめる」 (the whole book) or 「ほかの単語帳に移す」 (one word), owner 2026-12-05.
    @State private var moving: MoveRequest?
    /// 背表紙を変える › 写真を撮る / 写真から選ぶ (owner 2026-12-06, `SpinePhotoFlow`).
    @State private var spineRequest: SpinePhotoFlow.Request?

    struct MoveRequest: Identifiable {
        /// nil: the whole book.
        let stickerIds: [String]?
        var id: String { stickerIds?.joined(separator: ",") ?? "all" }
    }
    private var pictures: WordPictures { WordPictures.shared }

    private var book: Book? { store.book(bookId) }

    var body: some View {
        Group {
            if let book {
                page(book)
            } else {
                Color.clear
            }
        }
        .background(Theme.background.ignoresSafeArea())
        .navigationTitle(book?.title ?? "")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button { startRename() } label: { Label(L("名前を変える"), systemImage: "pencil") }
                    Menu { coverItems } label: { Label(L("表紙を変える"), systemImage: "book.closed") }
                    Menu { spineItems } label: { Label(L("背表紙を変える"), systemImage: "books.vertical") }
                        .accessibilityIdentifier("book.spine")
                    Button { moving = MoveRequest(stickerIds: nil) } label: {
                        Label(L("ほかの単語帳にまとめる"), systemImage: "arrow.triangle.merge")
                    }
                    .accessibilityIdentifier("book.merge")
                    Button(role: .destructive) { confirmDelete = true } label: {
                        Label(L("単語帳を削除"), systemImage: "trash")
                    }
                } label: {
                    Image(systemName: "ellipsis")
                        .accessibilityLabel(L("その他"))
                }
                .accessibilityIdentifier("book.menu")
            }
        }
        // Again when the book arrives (opened right after a save, before the shelf had read it) or gets words.
        .task(id: "\(bookId)-\(book?.entries.count ?? -1)") {
            guard let book else { return }
            // Words added before the numbers were kept: read again from the pages on this phone (once per launch).
            Task {
                await store.backfillNumbers(book.id)
                // Lessons of one volume told apart (owner 2026-12-06: 第四課 and 第五課 were mixed).
                await store.backfillLessons(book.id)
            }
            await dex.loadBookWords(book.stickerIds)
            dex.fillBookWords(book.stickerIds)
            await pictures.load(book.stickerIds.compactMap { dex.current($0)?.word?.headword })
            // B: words still without a picture (stopped by yesterday's 30, or added before) get theirs now.
            // The words' voices ready before they are tapped (two at a time, top of the list first).
            SoundService.shared.prefetch(book.ordered.compactMap { dex.current($0.stickerId)?.word?.headword })
            pictures.makeAll(book.ordered.map(\.stickerId).compactMap { id -> WordPictures.Job? in
                guard let w = dex.current(id)?.word else { return nil }
                return .init(headword: w.headword, pinyin: w.pinyin ?? "", meaning: Self.pictureMeaning(w), sentence: nil)
            })
        }
        .sheet(item: Binding(get: { shownPicture.map(PictureBox.init) }, set: { if $0 == nil { shownPicture = nil } })) { box in
            WordPictureSheet(picture: box.picture)
        }
        .sheet(item: $moving) { m in
            BookMoveSheet(sourceId: bookId, stickerIds: m.stickerIds) { target in
                moving = nil
                // The whole book went into the other: that book opens (this one is gone).
                if let target, m.stickerIds == nil || store.book(bookId) == nil { router.openBookId = target }
            }
        }
        .alert(L("名前を変える"), isPresented: $renaming) {
            TextField(L("単語帳の名前"), text: $newTitle)
            Button(L("キャンセル"), role: .cancel) {}
            Button(L("保存")) { saveTitle() }
        }
        .confirmationDialog(L("この単語帳を削除しますか？"), isPresented: $confirmDelete, titleVisibility: .visible) {
            Button(L("削除"), role: .destructive) { delete() }
            Button(L("キャンセル"), role: .cancel) {}
        } message: {
            Text(L("図鑑にある言葉は図鑑に残ります。この単語帳だけの言葉は消えます。"))
        }
        // The camera, then the cut-out of the cover in the same screen (owner 2026-11-30: 「単語帳の表紙を取ったらその画像が
        // 切り抜けるようにして、切り抜いてそれが表紙になるようにして」).
        .fullScreenCover(isPresented: $shooting) {
            CoverShootFlow { cover in
                shooting = false
                if let cover { setCover(cover) }
            }
        }
        .fullScreenCover(item: $cropping) { box in
            CoverCropView(photo: box.image) { cover in
                cropping = nil
                if let cover { setCover(cover) }
            }
        }
        .photosPicker(isPresented: $picking, selection: $pickedItem, matching: .images)
        .spinePhotoFlow($spineRequest)
        .onChange(of: pickedItem) { _, item in
            guard let item else { return }
            pickedItem = nil
            Task {
                guard let data = try? await item.loadTransferable(type: Data.self),
                      let image = await ImageTools.downsampledInBackground(data, maxSide: 2400) else { return }
                cropping = CoverPhotoBox(image: image)
            }
        }
        .fullScreenCover(item: Binding(get: { quiz.map(BookReviewHome.QuizBox.init) }, set: { if $0 == nil { quiz = nil } })) { box in
            BookQuizView(model: box.model, title: book?.title ?? "") { quiz = nil }
        }
        .fullScreenCover(item: Binding(get: { deep.map(BookReviewHome.DeepBox.init) }, set: { if $0 == nil { deep = nil } })) { box in
            ReviewDeepView(model: box.model)
        }
        .sheet(isPresented: $choosingColor) {
            ClothPicker(selected: book.map(BookCloth.value(for:))) { v in
                choosingColor = false
                guard let book else { return }
                Task {
                    if let m = await store.update(book.id, coverPath: .some(nil), coverColor: .some(BookCloth.hex(v))) {
                        router.showNotice(m)
                    }
                }
            }
            .presentationDetents([.height(260)])
            .presentationDragIndicator(.visible)
        }
    }

    // MARK: Page

    private func page(_ book: Book) -> some View {
        let progress = store.progress(book, dex: dex)
        return List {
            Section {
                hero(book, progress)
                    .listRowInsets(EdgeInsets(top: 8, leading: 20, bottom: 8, trailing: 20))
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
                HStack(spacing: 10) {
                    Button { startQuiz(book, dictation: false) } label: {
                        Text(L("復習する"))
                            .scaledFont(size: 16, weight: .semibold)
                            .foregroundStyle(.white)
                            .frame(maxWidth: .infinity, minHeight: 50)
                            .background(Theme.primary, in: RoundedRectangle(cornerRadius: 15, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("book.review")
                    // 聽寫の練習 (owner 2026-11-29: MTC の授業に聽寫はある): the book's words written from their sound; the day
                    // before the 聽寫 (and the day itself) it is the one to press.
                    Button { startQuiz(book, dictation: true) } label: {
                        Text(L("聽寫の練習"))
                            .scaledFont(size: 16, weight: .semibold)
                            .foregroundStyle(examSoon(book) ? Color.white : Theme.primaryInk)
                            .frame(maxWidth: .infinity, minHeight: 50)
                            .background(examSoon(book) ? Color(hex: 0xD9541A) : Theme.inset,
                                        in: RoundedRectangle(cornerRadius: 15, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("book.dictation")
                }
                .disabled(book.entries.isEmpty)
                .listRowInsets(EdgeInsets(top: 4, leading: 20, bottom: 8, trailing: 20))
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
            }
            // No 聽寫の日 row and no 表紙を変える row (owner 2026-12-06: 「表紙を変えるボタン消して。同じものが右上にある」
            // 「聽寫の日ボタンもいらない」): the cover is changed from ⋯, the 聽寫's day inside 聽寫の練習 (`DictationDaySheet`).
            Section {
                let filling = dex.fillingCount(book.stickerIds)
                if filling > 0 {
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.small)
                        Text(L("詳しい解説を作っています（残り\(filling)語）"))
                            .scaledFont(size: 13.5, weight: .medium)
                            .foregroundStyle(Theme.muted)
                    }
                    .listRowBackground(Theme.card)
                } else if dex.bookCardLimitedToday {
                    // The free day's explanations (10) are used up: meanings and readings are all there; the rest of
                    // the explanations are written tomorrow (owner 2026-11-29).
                    Text(L("無料の詳しい解説は1日10語までです。残りは明日入ります。"))
                        .scaledFont(size: 13.5, weight: .medium)
                        .foregroundStyle(Theme.muted)
                        .listRowBackground(Theme.card)
                        .accessibilityIdentifier("book.cardLimit")
                }
                // The textbook's order (owner 2026-12-01: 番号順に): each part's heading (引言, 課文一…) above its words.
                let shown = book.ordered.filter { !dex.bookWordsDeleted.contains($0.stickerId) }
                let parts = Set(shown.filter { $0.number != nil }.map { $0.section ?? "" })
                ForEach(Array(shown.enumerated()), id: \.element.stickerId) { i, e in
                    if parts.count > 1 || !(parts.first ?? "").isEmpty {
                        let head = Self.headings(e, before: i > 0 ? shown[i - 1] : nil)
                        // A lesson of its own above its parts (owner 2026-12-06: 「5課は5課として下に作って」).
                        if let lesson = head.lesson {
                            Text(verbatim: lesson)
                                .scaledFont(size: 19, weight: .bold)
                                .foregroundStyle(Theme.foreground)
                                .padding(.top, i == 0 ? 0 : 10)
                                .listRowBackground(Theme.card)
                                .accessibilityAddTraits(.isHeader)
                                .accessibilityIdentifier("book.lesson")
                        }
                        if let part = head.part {
                            Text(part)
                                .scaledFont(size: 13, weight: .semibold)
                                .foregroundStyle(Theme.primary)
                                .listRowBackground(Theme.card)
                                .accessibilityAddTraits(.isHeader)
                        }
                    }
                    wordRow(e)
                        .swipeActions(edge: .trailing) {
                            Button(role: .destructive) { remove(e.stickerId) } label: {
                                Label(L("外す"), systemImage: "minus.circle")
                            }
                        }
                        .swipeActions(edge: .leading) {
                            Button { moving = MoveRequest(stickerIds: [e.stickerId]) } label: {
                                Label(L("移す"), systemImage: "arrow.turn.up.right")
                            }
                            .tint(Theme.primary)
                        }
                }
            } header: {
                Text(L("\(book.entries.count)語"))
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        // Pull down: the book read again (numbers and parts changed on another phone, or by a fix on the server).
        .refreshable { await store.load(force: true) }
        .contentMargins(.bottom, router.barRoom(110, rail: 24), for: .scrollContent)
    }

    private func hero(_ book: Book, _ p: BookProgress) -> some View {
        HStack(alignment: .bottom, spacing: 16) {
            BookCoverView(book: book, width: 112, showsDue: false)
                .overlay {
                    if coverBusy {
                        Color.clear.waitBeam(true, cornerRadius: 6)
                    }
                }
            VStack(alignment: .leading, spacing: 4) {
                Text(book.title)
                    .scaledFont(size: 22, weight: .bold)
                    .foregroundStyle(Theme.foreground)
                    .lineLimit(3)
                    .fixedSize(horizontal: false, vertical: true)
                Text(L("\(p.words)語 ・ 覚えた \(p.learnedPercent)% ・ 今日の復習 \(p.due)"))
                    .scaledFont(size: 13.5, monospacedDigit: true)
                    .foregroundStyle(Theme.muted)
                    .fixedSize(horizontal: false, vertical: true)
                GeometryReader { g in
                    ZStack(alignment: .leading) {
                        Capsule().fill(Theme.border)
                        Capsule().fill(Color(hex: 0x34C759)).frame(width: g.size.width * p.learnedShare)
                    }
                }
                .frame(height: 4)
                .padding(.top, 4)
                .accessibilityHidden(true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .accessibilityElement(children: .combine)
    }

    /// The headings above a word: its lesson's name above the lesson's first word (第五課), its part's name (引言,
    /// 課文一) above the part's first word, or 「そのほか」 above the words without a number after the numbered ones.
    static func headings(_ e: Book.Entry, before: Book.Entry?) -> (lesson: String?, part: String?) {
        if e.number != nil {
            let (lesson, part) = BookOrder.split(e.section)
            let previous = before?.number == nil ? nil : before
            let lessonHead = lesson.flatMap { l in previous == nil || BookOrder.split(previous?.section).lesson != l ? l : nil }
            // A numbered word whose part is not known goes on under the heading above it (no 「番号」 heading between
            // the parts: owner 2026-12-01 saw 課文一 and 番号 take turns).
            guard let part, !part.isEmpty else { return (lessonHead, nil) }
            let partHead = previous == nil || previous?.section != e.section || lessonHead != nil ? part : nil
            return (lessonHead, partHead)
        }
        guard let before, before.number != nil else { return (nil, nil) }
        return (nil, L("そのほか"))
    }

    @ViewBuilder private func wordRow(_ e: Book.Entry) -> some View {
        if let s = dex.current(e.stickerId), let w = s.word {
            Button { router.openDetail(s, zoom: false) } label: {
                HStack(alignment: .center, spacing: 12) {
                    if let n = e.number {
                        // The number as the textbook prints it (01).
                        Text(verbatim: String(format: "%02d", n))
                            .scaledFont(size: 13, weight: .semibold, monospacedDigit: true)
                            .foregroundStyle(Theme.muted)
                            .frame(minWidth: 22, alignment: .leading)
                            .accessibilityHidden(true)
                    }
                    if pictures.shows, pictures.picture(w.headword) != nil || pictures.making.contains(w.headword) {
                        WordPictureThumb(picture: pictures.picture(w.headword), making: pictures.making.contains(w.headword))
                    }
                    // Bigger (owner 2026-12-02: 「単語の見出しの文字を大きくして」); the reading keeps the app's proportions
                    // to the character (`ZhuyinWordView`'s own scale, never set here).
                    ZhuyinWordView(headword: w.headword, zhuyin: w.readingZhuyin, size: 27, pinyin: w.pinyin, language: w.language)
                    Spacer(minLength: 8)
                    Text(ReaderLanguage.shown(w.meaningJa))
                        .scaledFont(size: 14)
                        .foregroundStyle(Theme.muted)
                        .lineLimit(2)
                        .multilineTextAlignment(.trailing)
                    // No memory % in the list for now (owner 2026-12-02: 「単語帳の記憶のパーセント取りあえず消して」).
                    // Every word can be heard from the list (owner 2026-12-01: 「全ての単語に発音ボタンつけて」).
                    Button { SoundService.shared.speak(w.headword) } label: {
                        Image(systemName: "speaker.wave.2.fill")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(Theme.primary)
                            .frame(width: 34, height: 34)
                            .background(Theme.primary.opacity(0.12), in: Circle())
                    }
                    .buttonStyle(.borderless)
                    .accessibilityLabel(L("発音を聞く"))
                    .accessibilityIdentifier("book.word.speak")
                }
                .contentShape(.rect)
                .waitBeam(dex.generatingWords.contains(s.wordId), cornerRadius: 10, small: true)
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("book.word")
            .contextMenu {
                Button { moving = MoveRequest(stickerIds: [e.stickerId]) } label: {
                    Label(L("ほかの単語帳に移す"), systemImage: "arrow.turn.up.right")
                }
                // A (owner 2026-11-29): a word's picture, made or made again (Pro).
                if pictures.shows {
                    if let p = pictures.picture(w.headword) {
                        Button { shownPicture = p } label: { Label(L("絵を見る"), systemImage: "photo") }
                    }
                    Button {
                        pictures.make(.init(headword: w.headword, pinyin: w.pinyin ?? "", meaning: Self.pictureMeaning(w),
                                            sentence: nil, force: pictures.picture(w.headword) != nil))
                    } label: {
                        Label(pictures.picture(w.headword) == nil ? L("絵を作る") : L("絵を作り直す"), systemImage: "wand.and.stars")
                    }
                    .disabled(pictures.making.contains(w.headword) || pictures.limitedToday)
                }
            }
        } else {
            HStack {
                RoundedRectangle(cornerRadius: 4).fill(Theme.border).frame(width: 64, height: 18)
                Spacer()
                RoundedRectangle(cornerRadius: 4).fill(Theme.border.opacity(0.7)).frame(width: 90, height: 14)
            }
            .redacted(reason: .placeholder)
            .accessibilityHidden(true)
        }
    }

    /// The meaning sent with a picture request (the headword when the meaning is not written yet).
    private static func pictureMeaning(_ w: Word) -> String {
        let m = ReaderLanguage.shown(w.meaningJa)
        return m.isEmpty ? w.headword : m
    }

    /// The 聽寫 is tomorrow or today.
    private func examSoon(_ book: Book) -> Bool {
        guard let day = book.examDate else { return false }
        let today = Calendar.current.startOfDay(for: Date())
        let days = Calendar.current.dateComponents([.day], from: today, to: day).day ?? 99
        return days >= 0 && days <= 1
    }

    private func startQuiz(_ book: Book, dictation: Bool) {
        SoundService.shared.pon(open: true)
        if !dictation, StudyFeature.enabled {
            deep = StudyReviewModel(title: book.title, books: [book], store: store, dex: dex, minutes: profile.dailyMinutes,
                                    dailyLimit: profile.effectiveReviewLimit, fast: false)
            return
        }
        quiz = BookQuizModel(bookId: book.id, books: store, dex: dex, minutes: profile.dailyMinutes,
                             dailyLimit: profile.effectiveReviewLimit, dictation: dictation)
    }

    // MARK: Cover

    @ViewBuilder private var coverItems: some View {
        if SystemCameraPicker.isAvailable {
            Button { shooting = true } label: { Label(L("写真を撮る"), systemImage: "camera") }
        }
        Button { picking = true } label: { Label(L("写真から選ぶ"), systemImage: "photo.on.rectangle") }
        Button { choosingColor = true } label: { Label(L("色を選ぶ"), systemImage: "paintpalette") }
    }

    @ViewBuilder private var spineItems: some View {
        if SystemCameraPicker.isAvailable {
            Button { spineRequest = .init(bookId: bookId, source: .camera) } label: { Label(L("写真を撮る"), systemImage: "camera") }
        }
        Button { spineRequest = .init(bookId: bookId, source: .library) } label: {
            Label(L("写真から選ぶ"), systemImage: "photo.on.rectangle")
        }
        if book?.spinePath != nil {
            Button {
                Task { if let m = await store.update(bookId, spinePath: .some(nil)) { router.showNotice(m) } }
            } label: { Label(L("元の背表紙に戻す"), systemImage: "arrow.uturn.backward") }
        }
    }

    private func setCover(_ image: UIImage) {
        guard let book else { return }
        coverBusy = true
        Task {
            if let m = await store.setCover(book.id, photo: image) { router.showNotice(m) }
            coverBusy = false
        }
    }

    // MARK: Changes

    private func startRename() {
        newTitle = book?.title ?? ""
        renaming = true
    }

    private func saveTitle() {
        guard let book else { return }
        let t = newTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty, t != book.title else { return }
        Task { if let m = await store.update(book.id, title: String(t.prefix(80))) { router.showNotice(m) } }
    }

    private func delete() {
        guard let book else { return }
        Task {
            if let m = await store.delete(book.id) {
                router.showNotice(m)
            } else {
                onDeleted()
            }
        }
    }

    private func remove(_ stickerId: String) {
        Task { if let m = await store.remove([stickerId], from: bookId) { router.showNotice(m) } }
    }
}

/// 表紙を変える › 色を選ぶ: the cloth colours.
private struct ClothPicker: View {
    let selected: UInt32?
    let onPick: (UInt32) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(L("表紙の色")).scaledFont(size: 17, weight: .semibold).foregroundStyle(Theme.foreground)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12), count: 5), spacing: 14) {
                ForEach(BookCloth.colors, id: \.self) { v in
                    Button { onPick(v) } label: {
                        UnevenRoundedRectangle(topLeadingRadius: 3, bottomLeadingRadius: 3, bottomTrailingRadius: 6, topTrailingRadius: 6)
                            .fill(Color(hex: v))
                            .aspectRatio(3 / 4, contentMode: .fit)
                            .overlay {
                                if selected == v {
                                    Image(systemName: "checkmark")
                                        .font(.system(size: 15, weight: .bold))
                                        .foregroundStyle(BookCloth.ink(for: v))
                                }
                            }
                            .shadow(color: .black.opacity(0.2), radius: 2, y: 1)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(L("表紙の色"))
                    .accessibilityAddTraits(selected == v ? .isSelected : [])
                }
            }
        }
        .padding(20)
    }
}

/// The system camera, for a book's cover (its own photo of the textbook's cover, owner 2026-11-29: 「自分で写真撮って
/// 表紙を追加できるようにもしたい」).
struct SystemCameraPicker: UIViewControllerRepresentable {
    static var isAvailable: Bool { UIImagePickerController.isSourceTypeAvailable(.camera) }

    let onDone: (UIImage?) -> Void

    func makeUIViewController(context: Context) -> UIImagePickerController {
        let c = UIImagePickerController()
        c.sourceType = .camera
        c.cameraCaptureMode = .photo
        c.delegate = context.coordinator
        return c
    }

    func updateUIViewController(_ uiViewController: UIImagePickerController, context: Context) {}

    func makeCoordinator() -> Coordinator { Coordinator(onDone: onDone) }

    final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        let onDone: (UIImage?) -> Void
        init(onDone: @escaping (UIImage?) -> Void) { self.onDone = onDone }

        func imagePickerController(_ picker: UIImagePickerController, didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
            onDone(info[.originalImage] as? UIImage)
        }

        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) { onDone(nil) }
    }
}

/// The camera for a cover, then the cut-out of the cover from the photo just taken (`CoverCropView`), in one screen.
private struct CoverShootFlow: View {
    let onDone: (UIImage?) -> Void
    @State private var photo: UIImage?

    var body: some View {
        if let photo {
            CoverCropView(photo: photo, onDone: onDone)
        } else {
            SystemCameraPicker { image in
                if let image { photo = image } else { onDone(nil) }
            }
            .ignoresSafeArea()
        }
    }
}

private struct CoverPhotoBox: Identifiable {
    let id = UUID()
    let image: UIImage
}

private struct PictureBox: Identifiable {
    let picture: WordPictures.Picture
    var id: String { picture.url }
}
