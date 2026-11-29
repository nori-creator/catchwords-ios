import UIKit

/// 文字で撮る単語帳: one photographed page, read (`PageReader`, on this phone) and its words streamed in one by one
/// (`PageWordsAPI.read`). Owner 2026-11-28〜29: 30 words per read, 「続きを読む」 from where it stopped, all ticked at first
/// except names and words already in the dex, added in one go to a wordbook named after the page's heading.
@Observable
final class TextScanModel {
    enum Phase: Equatable {
        /// Vision is reading the page, or words are coming in.
        case reading
        case ready
        case failed(String)
        case saving
        case saved(Int)
    }

    /// The page as shown (upright, so the boxes match it).
    let photo: UIImage
    private(set) var page: PageText = .empty
    private(set) var words: [PageWord] = []
    private(set) var picked: Set<String> = []
    private(set) var phase: Phase = .reading
    /// Where 「続きを読む」 starts; nil once the page is done (or before the first read ends).
    private(set) var next: Int?
    /// Free words left today (nil: no limit).
    private(set) var left: Int?
    /// Today's free words are used up with words still on the page.
    private(set) var limitReached = false
    /// The photo had no Chinese characters (taken in 文字 mode by mistake: offer 写真).
    private(set) var noText = false
    /// The read that is running started at this position (「もう一度」 after a failure starts here again).
    private var readFrom = 0
    /// The save's destination: a new wordbook named `bookTitle`, or an existing one.
    var bookId: String?
    /// The id of the book this page makes when no existing book was chosen (made once, so a retry adds to it).
    private var newBookId = UUID().uuidString.lowercased()
    var bookTitle: String
    private(set) var books: [BookSummary] = []
    /// Words that are already in the dex (shown 「図鑑にある」, not ticked).
    @ObservationIgnored private let owned: (String) -> Bool
    @ObservationIgnored private var task: Task<Void, Never>?
    /// The last read broke off (network, server) after some words came.
    private(set) var stoppedEarly = false
    /// Words that came in the read that is running (its progress bar, out of 30).
    private(set) var readCount = 0

    init(photo: UIImage, owned: @escaping (String) -> Bool) {
        self.photo = PageReader.upright(photo)
        self.owned = owned
        self.bookTitle = Self.defaultTitle()
    }

    var isReading: Bool { phase == .reading }
    var pickedCount: Int { words.filter { picked.contains($0.headword) }.count }
    var destinationName: String {
        if let bookId, let b = books.first(where: { $0.id == bookId }) { return b.title }
        return bookTitle
    }

    func isOwned(_ w: PageWord) -> Bool { owned(w.headword) }

    func start() {
        guard !isPreview else { return }
        task?.cancel()
        task = Task {
            page = await PageReader.read(photo)
            guard !Task.isCancelled else { return }
            guard page.hasHan else {
                noText = true
                phase = .ready
                return
            }
            if !page.heading.isEmpty { bookTitle = page.heading }
            await read(from: 0)
        }
        Task { books = await PageWordsAPI.books() }
    }

    func readMore() {
        guard phase != .reading, let next, !limitReached else { return }
        task = Task { await read(from: next) }
    }

    func retry() {
        guard phase != .reading else { return }
        task = Task { await read(from: readFrom) }
    }

    func cancel() { task?.cancel() }

    private func read(from: Int) async {
        readFrom = from
        readCount = 0
        phase = .reading
        next = nil
        var failure: String?
        do {
            for try await ev in PageWordsAPI.read(text: page.text, from: from, skip: words.map(\.headword)) {
                switch ev {
                case .word(let w):
                    guard !words.contains(where: { $0.headword == w.headword }) else { continue }
                    words.append(w)
                    readCount += 1
                    if !w.isName, !owned(w.headword) { picked.insert(w.headword) }
                case .done(let n, _, let l):
                    next = n
                    left = l
                    limitReached = l == 0 && n != nil
                case .failed(let m):
                    failure = m
                }
            }
        } catch is CancellationError {
            return
        } catch APIError.limit(_) {
            limitReached = true
        } catch {
            failure = error.localizedDescription
        }
        guard !Task.isCancelled else { return }
        // A read that broke off after some words keeps them; 「もう一度」 under the list starts it again.
        stoppedEarly = failure != nil && !words.isEmpty
        if let failure, words.isEmpty {
            phase = .failed(failure)
        } else {
            phase = .ready
            if !words.isEmpty { Haptics.success() }
        }
    }

    func toggle(_ w: PageWord) {
        guard phase != .reading, phase != .saving else { return }
        if picked.contains(w.headword) { picked.remove(w.headword) } else { picked.insert(w.headword) }
        Haptics.selection()
    }

    /// 「すべて選択」 / 「選択を解除」 (names and dex words are left out of 「すべて選択」, as at first).
    func toggleAll() {
        guard phase != .reading else { return }
        if pickedCount > 0 {
            picked.removeAll()
        } else {
            picked = Set(words.filter { !$0.isName && !owned($0.headword) }.map(\.headword))
            if picked.isEmpty { picked = Set(words.map(\.headword)) }
        }
        Haptics.selection()
    }

    /// 「n語を単語帳に追加」.
    func add() async -> Bool {
        let chosen = words.filter { picked.contains($0.headword) }
        guard !chosen.isEmpty, phase == .ready else { return false }
        phase = .saving
        var crops: [String: UIImage] = [:]
        for w in chosen { if let c = PageWordsAPI.crop(photo, page: page, word: w) { crops[w.headword] = c } }
        do {
            // A new book's id is made once and kept, so trying again after a failure adds to the same book.
            let target = bookId ?? newBookId
            newBookId = target
            let added = try await PageWordsAPI.add(words: chosen, crops: crops, bookId: target,
                                                   title: bookTitle.isEmpty ? Self.defaultTitle() : bookTitle)
            saved = (added.book.id, added.entries.map(\.stickerId))
            // The page stays on this phone for the review on the page (never uploaded).
            let (photo, page) = (self.photo, self.page)
            let pairs = added.entries.map { (stickerId: $0.stickerId, headword: $0.headword) }
            Task { await PageStore.shared.save(photo: photo, page: page, words: chosen, added: pairs, bookId: added.book.id) }
            phase = .saved(added.entries.count)
            // B (owner 2026-11-29): the added words get their pictures one after another (Pro; the server skips words
            // that already have one, at no cost).
            WordPictures.shared.makeAll(chosen.map {
                WordPictures.Job(headword: $0.headword, pinyin: $0.pinyin, meaning: $0.meaning.isEmpty ? $0.headword : $0.meaning, sentence: nil)
            })
            Haptics.success()
            return true
        } catch {
            phase = .ready
            failureNotice = SaveFailure.message(for: error)
            Haptics.warning()
            return false
        }
    }

    /// The last save's failure, shown under the button until the next try.
    var failureNotice: String?
    /// The book the words went into and the words' stickers (the shelf opens it; their explanations are written next).
    private(set) var saved: (bookId: String, stickerIds: [String])?

    /// A fixed page and its words, for the UI previews (`TextScanPreview`): nothing is read or sent.
    @ObservationIgnored private(set) var isPreview = false

    #if DEBUG
    static func preview(photo: UIImage, page: PageText, words: [PageWord], reading: Bool, next: Int?, owned: Set<String>) -> TextScanModel {
        let m = TextScanModel(photo: photo, owned: { owned.contains($0) })
        m.isPreview = true
        m.page = page
        m.words = words
        m.readCount = words.count
        m.picked = Set(words.filter { !$0.isName && !owned.contains($0.headword) }.map(\.headword))
        m.phase = reading ? .reading : .ready
        m.next = next
        if !page.heading.isEmpty { m.bookTitle = page.heading }
        return m
    }
    #endif

    /// 「単語帳 11月29日」: a wordbook's name when the page has no heading.
    static func defaultTitle(_ now: Date = Date()) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: L10n.lang)
        f.setLocalizedDateFormatFromTemplate("MMMd")
        return L("単語帳 \(f.string(from: now))")
    }
}
