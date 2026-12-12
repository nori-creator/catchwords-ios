#if DEBUG
import SwiftUI

/// The wordbooks' screens for the UI previews on CI (`shelf`, `shelf-panel`, `shelf-spines`, `shelf-list`, `shelf-plain`,
/// `shelf-empty`, `book`): made-up books and words, nothing read from or sent to the server.
enum BooksPreviewData {
    /// (title, words, learned, due, cloth, 聽寫 in days)
    static let shelf: [(String, Int, Int, Int, UInt32?, Int?)] = [
        ("第3課 減少垃圾，從生活開始", 38, 9, 12, 0x3E5C76, 3),
        ("第4課 搬家", 26, 1, 5, 0x7A4E63, 10),
        ("上課筆記", 41, 14, 3, nil, nil),
        ("第1課 你好", 30, 27, 0, 0xA9432E, nil),
        ("第2課 我的家人", 34, 26, 4, 0x284B86, nil),
        ("實用會話", 96, 38, 7, 0xE6DFD1, nil),
        ("新聞華語選讀", 54, 6, 9, 0x24282D, nil),
        ("成語小故事", 30, 16, 0, 0xC9932E, nil),
        ("華語常用詞", 210, 99, 6, 0x16324F, nil),
        ("第5課 週末去哪裡", 45, 2, 11, 0x2F5D50, 17),
    ]

    static let notebookPath = "preview/book-cover-notebook.jpg"

    /// The learner's own photo of a notebook's cover (drawn here: no real cover is kept in the app or the repository).
    static let notebook: UIImage = {
        let size = CGSize(width: 600, height: 800)
        return UIGraphicsImageRenderer(size: size).image { ctx in
            UIColor(red: 0.16, green: 0.24, blue: 0.33, alpha: 1).setFill()
            ctx.fill(CGRect(origin: .zero, size: size))
            // The paper's grain under the lamp.
            for i in 0..<160 {
                let y = CGFloat(i) * 5
                UIColor(white: 1, alpha: i % 2 == 0 ? 0.025 : 0.0).setFill()
                ctx.fill(CGRect(x: 0, y: y, width: size.width, height: 2))
            }
            UIColor(red: 0.95, green: 0.93, blue: 0.87, alpha: 1).setFill()
            let label = CGRect(x: 120, y: 250, width: 360, height: 190)
            ctx.cgContext.addPath(UIBezierPath(roundedRect: label, cornerRadius: 10).cgPath)
            ctx.cgContext.fillPath()
            UIColor(red: 0.16, green: 0.24, blue: 0.33, alpha: 0.5).setFill()
            for k in 0..<3 { ctx.fill(CGRect(x: 150, y: 330 + CGFloat(k) * 34, width: 300, height: 2)) }
            let attrs: [NSAttributedString.Key: Any] = [
                .font: UIFont(name: "PingFangTC-Semibold", size: 54) ?? .boldSystemFont(ofSize: 54),
                .foregroundColor: UIColor(red: 0.16, green: 0.2, blue: 0.27, alpha: 1),
            ]
            ("上課筆記" as NSString).draw(at: CGPoint(x: 192, y: 262), withAttributes: attrs)
            UIColor(red: 0.85, green: 0.3, blue: 0.2, alpha: 1).setFill()
            ctx.fill(CGRect(x: 0, y: 700, width: size.width, height: 18))
        }
    }()

    static func books() -> [Book] {
        ImageCache.shared.set(notebook, for: notebookPath)
        return shelf.enumerated().map { i, b in
            let entries = (0..<b.1).map { Book.Entry(stickerId: "pb\(i)-\($0)", cropPath: nil, position: $0) }
            let exam = b.5.map { Book.dayString(Calendar.current.date(byAdding: .day, value: $0, to: Date()) ?? Date()) }
            return Book(id: "preview-book-\(i)", title: b.0, coverPath: b.4 == nil ? notebookPath : nil,
                        coverColor: b.4.map(BookCloth.hex), examDay: exam, entries: entries)
        }
    }

    /// Each book's learned and due words, as reviews.
    static func reviews() -> [String: ReviewState] {
        var out: [String: ReviewState] = [:]
        let now = Date()
        for (i, b) in shelf.enumerated() {
            for k in 0..<b.1 {
                let id = "pb\(i)-\(k)"
                if k < b.2 {
                    out[id] = ReviewState(id: id, stickerId: id, ease: 2.5, intervalDays: 14, repetitions: 4,
                                          lastReviewedAt: now.addingTimeInterval(-86_400), dueAt: now.addingTimeInterval(86_400 * 13))
                } else if k < b.2 + b.3 {
                    out[id] = ReviewState(id: id, stickerId: id, ease: 2.3, intervalDays: 1, repetitions: 1,
                                          lastReviewedAt: now.addingTimeInterval(-86_400 * 2), dueAt: now.addingTimeInterval(-3600))
                } else {
                    out[id] = ReviewState(id: id, stickerId: id, ease: 2.5, intervalDays: 0, repetitions: 0,
                                          lastReviewedAt: nil, dueAt: now.addingTimeInterval(3600))
                }
            }
        }
        return out
    }

    /// The first book's words, from the page the text-scan preview reads.
    static func words() -> [Sticker] {
        TextScanPreviewData.words.enumerated().compactMap { k, w in
            let json = #"{"id":"pw\#(k)","headword":"\#(w.0)","reading_zhuyin":"\#(w.2)","pinyin":"\#(w.1)","meaning_ja":"\#(w.3)","language":"zh-TW"}"#
            guard let word = try? JSONDecoder().decode(Word.self, from: Data(json.utf8)) else { return nil }
            return Sticker(id: "pb0-\(k)", wordId: "pw\(k)", objectImageUrl: nil, cutoutImageUrl: nil, selfieImageUrl: nil,
                           caption: nil, locationName: nil, takenAt: Date().addingTimeInterval(-86_400 * 3), captureType: "scan",
                           word: word)
        }
    }
}

/// The shelf as it opens (`material`, `layout` and the panel set for the photograph).
struct ShelfPreview: View {
    var material: ShelfMaterial = .oak
    var layout: ShelfLayout = .three
    var panel = false
    var empty = false
    @Environment(BookStore.self) private var store
    @Environment(DexStore.self) private var dex
    @Environment(AppRouter.self) private var router

    init(material: ShelfMaterial = .oak, layout: ShelfLayout = .three, panel: Bool = false, empty: Bool = false) {
        self.material = material
        self.layout = layout
        self.panel = panel
        self.empty = empty
        UserDefaults.standard.set(material.rawValue, forKey: "shelf.material")
        UserDefaults.standard.set(layout.rawValue, forKey: "shelf.layout")
        UserDefaults.standard.set(ShelfDetails().raw, forKey: "shelf.details")
    }

    var body: some View {
        BookShelfView(startsWithPanel: panel)
        .onAppear {
            router.tab = .dex
            router.dexBooks = true
            store.preview(empty ? [] : BooksPreviewData.books())
            for (k, v) in BooksPreviewData.reviews() { dex.reviews[k] = v }
        }
    }
}

/// One book's page: its words, some learned, some still being explained.
struct BookPagePreview: View {
    @Environment(BookStore.self) private var store
    @Environment(DexStore.self) private var dex

    var body: some View {
        NavigationStack {
            BookPageView(bookId: "preview-book-0") {}
        }
        .onAppear {
            var list = BooksPreviewData.books()
            let words = BooksPreviewData.words()
            list[0].entries = words.enumerated().map { Book.Entry(stickerId: $0.element.id, cropPath: nil, position: $0.offset) }
            store.preview(list)
            dex.previewBookWords(words)
            for (k, v) in BooksPreviewData.reviews() { dex.reviews[k] = v }
        }
    }
}

/// ほかの単語帳にまとめる (owner 2026-12-05): the first book about to go into one of the others.
struct BookMovePreview: View {
    @Environment(BookStore.self) private var store
    @Environment(DexStore.self) private var dex

    var body: some View {
        Group {
            if let first = store.books.first {
                BookMoveSheet(sourceId: first.id, stickerIds: nil) { _ in }
            } else {
                Color.clear
            }
        }
        .onAppear {
            var list = BooksPreviewData.books()
            let words = BooksPreviewData.words()
            list[0].entries = words.enumerated().map { Book.Entry(stickerId: $0.element.id, cropPath: nil, position: $0.offset) }
            store.preview(list)
            dex.previewBookWords(words)
        }
    }
}

/// 表紙を切り抜く (owner 2026-11-30): the notebook's cover photographed at a slant on a desk (drawn here, like the cover).
struct CoverCropPreview: View {
    static let deskPhoto: UIImage = {
        let size = CGSize(width: 900, height: 1200)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: size, format: format).image { ctx in
            let c = ctx.cgContext
            // The desk: oak, its grain running across.
            UIColor(red: 0.62, green: 0.45, blue: 0.3, alpha: 1).setFill()
            c.fill(CGRect(origin: .zero, size: size))
            for i in 0..<120 {
                let y = CGFloat(i) * 10 + CGFloat((i * 37) % 7)
                UIColor(red: 0.5, green: 0.35, blue: 0.22, alpha: i % 3 == 0 ? 0.35 : 0.15).setFill()
                c.fill(CGRect(x: 0, y: y, width: size.width, height: CGFloat(1 + i % 3)))
            }
            // The notebook, turned a little, with its shadow on the desk.
            c.saveGState()
            c.translateBy(x: size.width / 2 + 20, y: size.height / 2 + 30)
            c.rotate(by: -0.12)
            c.setShadow(offset: CGSize(width: 10, height: 18), blur: 26, color: UIColor.black.withAlphaComponent(0.45).cgColor)
            let book = CGRect(x: -270, y: -360, width: 540, height: 720)
            BooksPreviewData.notebook.draw(in: book)
            c.restoreGState()
        }
    }()

    var body: some View {
        CoverCropView(photo: Self.deskPhoto) { _ in }
    }
}
#endif
