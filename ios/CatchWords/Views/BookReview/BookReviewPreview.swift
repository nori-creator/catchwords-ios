#if DEBUG
import SwiftUI

/// The wordbook review's screens for the UI previews on CI (`bookquiz`, `bookquiz-answered`, `bookquiz-tone`,
/// `bookquiz-say`, `bookquiz-done`, `bookquiz-card`, `bookreview`): the text-scan preview's page as the learner's own
/// page, its words in the first book, nothing read from or sent to the server.
enum BookReviewPreviewData {
    /// Example sentences for the cloze (made up for the preview).
    static let sentences = ["我們要減少垃圾。", "垃圾車每天晚上都來。", "大家都喜歡這個音樂。"]

    @MainActor
    static func install(books: BookStore, dex: DexStore, withPage: Bool = true) -> [BookQuizWord] {
        var list = BooksPreviewData.books()
        let stickers = BooksPreviewData.words()
        list[0].entries = stickers.enumerated().map { Book.Entry(stickerId: $0.element.id, cropPath: nil, position: $0.offset) }
        books.preview(list)
        dex.previewBookWords(stickers)
        for (k, v) in BooksPreviewData.reviews() { dex.reviews[k] = v }
        let (image, page) = TextScanPreviewData.page()
        var words: [StoredPage.Word] = []
        var from = page.text.startIndex
        for s in stickers {
            guard let w = s.word, let r = page.text.range(of: w.headword, range: from..<page.text.endIndex) else { continue }
            let at = page.text.utf16.distance(from: page.text.startIndex, to: r.lowerBound)
            words.append(StoredPage.Word(stickerId: s.id, headword: w.headword, boxes: page.lineBoxes(at: at, length: w.headword.utf16.count)))
            from = r.upperBound
        }
        if withPage {
            let stored = StoredPage(id: "preview-page", bookId: list[0].id, createdAt: Date().addingTimeInterval(-86_400 * 4),
                                    width: Int(image.size.width), height: Int(image.size.height), words: words)
            PageStore.shared.preview(stored, image: image)
        }
        return stickers.enumerated().compactMap { k, s in
            guard let w = s.word else { return nil }
            return BookQuizWord(stickerId: s.id, headword: w.headword, zhuyin: w.readingZhuyin ?? "", meaning: w.meaningJa,  // lang-ok: preview fixture
                                sentence: k == 1 ? sentences[0] : nil, intervalDays: k == 0 ? 0 : 3, reviewed: k != 0,
                                memory: k == 0 ? nil : 81, dueAt: Date(), order: k)
        }
    }

    static func items(_ words: [BookQuizWord]) -> [BookQuizItem] {
        let kinds: [(BookStage, BookQuizKind)] = [(.see, .meaningToWord), (.see, .meaningToWord), (.hear, .tone),
                                                  (.hear, .listenMeaning), (.say, .say), (.say, .cloze)]
        return kinds.enumerated().compactMap { i, k in
            guard words.indices.contains(i) else { return nil }
            var w = words[i]
            if k.1 == .cloze {
                w = BookQuizWord(stickerId: w.stickerId, headword: words[1].headword, zhuyin: w.zhuyin, meaning: w.meaning,  // lang-ok: preview fixture
                                 sentence: sentences[0], intervalDays: 3, reviewed: true, memory: 81, dueAt: Date(), order: i)
            }
            return BookQuizItem(id: "preview-\(i)", word: w, stage: k.0, kind: k.1)
        }
    }
}

struct BookQuizPreview: View {
    enum Scene { case ask, answered, tone, say, done, card, write, dictation }
    let scene: Scene
    @Environment(BookStore.self) private var books
    @Environment(DexStore.self) private var dex
    @State private var model: BookQuizModel?

    var body: some View {
        Group {
            if let model {
                BookQuizView(model: model, title: BooksPreviewData.shelf[0].0) {}
            } else {
                Color(hex: 0x0B1220).ignoresSafeArea()
            }
        }
        .onAppear {
            let words = BookReviewPreviewData.install(books: books, dex: dex, withPage: scene != .card)
            let items = BookReviewPreviewData.items(words)
            switch scene {
            case .ask: model = .preview(books: books, dex: dex, items: items, index: 1)
            case .answered: model = .preview(books: books, dex: dex, items: items, index: 1, answered: true)
            case .tone: model = .preview(books: books, dex: dex, items: items, index: 2)
            case .say: model = .preview(books: books, dex: dex, items: items, index: 4)
            case .done: model = .preview(books: books, dex: dex, items: items, index: 0, finished: true)
            case .card: model = .preview(books: books, dex: dex, items: items, index: 0)
            case .write, .dictation:
                // ④: 段4 書ける on 紙類-like two characters (減少 from the page), traced, or written from the sound.
                let w = words[0]
                let item = BookQuizItem(id: "preview-write", word: w, stage: .write, kind: .write)
                model = .preview(books: books, dex: dex, items: [item] + items, index: 0, dictation: scene == .dictation)
            }
        }
    }
}

struct BookReviewHomePreview: View {
    @Environment(BookStore.self) private var books
    @Environment(DexStore.self) private var dex
    @Environment(AppRouter.self) private var router
    @State private var ready = false

    var body: some View {
        Group {
            if ready { BookReviewHome() } else { Color.clear }
        }
        .onAppear {
            _ = BookReviewPreviewData.install(books: books, dex: dex)
            router.tab = .review
            router.reviewBooks = true
            router.reviewStudy = false
            ready = true
        }
    }
}
#endif
