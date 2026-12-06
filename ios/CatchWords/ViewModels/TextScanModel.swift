import UIKit

/// 文字で撮る単語帳: one photographed page, read (`PageReader`, on this phone) and its words streamed in one by one
/// (`PageWordsAPI.read`). Owner 2026-11-28〜29: 30 words per read, 「続きを読む」 from where it stopped, all ticked at first
/// except words already in the dex (names too since 2026-12-06), added in one go to the wordbook the page belongs to.
///
/// 連続スキャン (owner 2026-12-06): each page taken is one of these, read one after another in the background
/// (`TextScanSession`); the words come in at the pace the owner chose (「速さは普通」, one every 0.28 s), each with its
/// note (`onReveal`: the 澄んだ粒 bell and a light tap).
@Observable
final class TextScanModel: Identifiable {
    enum Phase: Equatable {
        /// Taken, waiting for the pages before it to be read.
        case waiting
        /// Vision is reading the page, or words are coming in.
        case reading
        case ready
        case failed(String)
        case saving
        case saved(Int)
    }

    let id = UUID()
    /// The page as shown (upright, so the boxes match it).
    let photo: UIImage
    private(set) var page: PageText = .empty
    private(set) var words: [PageWord] = []
    private(set) var picked: Set<String> = []
    private(set) var phase: Phase = .waiting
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
    /// The page is a textbook's numbered vocabulary list: its headwords were read first, with their numbers (owner
    /// 2026-11-30); its examples' words come with 「例文の言葉も読む」.
    private(set) var isList = false
    /// The examples' pass has run (or is running) for this page.
    private(set) var examplesRead = false
    /// The read that is running is the examples' (its 「続きを読む」 goes on with the examples).
    private var readingExamples = false
    /// The learner renamed the book (the page's title from the AI no longer replaces it).
    var titleChosen = false
    /// The learner chose where the words go (the page's titles no longer move it, `BookMatch`).
    private(set) var destinationChosen = false
    /// The lesson's title as the AI read it (a second reading of the running head).
    private var aiTitle: String?
    /// The characters pressed or drawn round on the photo while they are read as a word (UTF-16 units of the text).
    private(set) var looking: Range<Int>?
    /// The free words are used up, or the press found nothing (shown for a moment under the photo).
    private(set) var tapNotice: String?
    /// The words the other pages of the scan already have (never read twice, `TextScanSession`).
    @ObservationIgnored var others: () -> [String] = { [] }
    /// A word has come (`index`: its place in this read, from 0): the session plays its note.
    @ObservationIgnored var onReveal: ((PageWord, Int) -> Void)?
    /// The phone has read the page's characters (`prepare`).
    private(set) var prepared = false
    /// The page small (240 px): the camera's pile and the review's strip draw this, never the whole photo (a 12 MP
    /// photo drawn at 44 pt still takes its full size in memory).
    private(set) var thumb: UIImage?
    /// The last word that came, while its read runs (the photo's band follows it, its row shines once).
    private(set) var lastWord: PageWord?
    /// When the last word came (the next waits until `revealGap` has passed).
    @ObservationIgnored private var lastReveal: ContinuousClock.Instant?

    /// 「速さは普通」 (owner 2026-12-06, the proposal page's ふつう): one word every 0.28 s at most, however fast they come
    /// from the server — fast enough not to wait, slow enough to see each one land.
    static let revealGap: Duration = .milliseconds(280)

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

    /// Reads the page's characters on this phone (Vision), once (a second call waits for the first). A page with none is
    /// marked `noText`.
    func prepare() async {
        if let preparing { await preparing.value; return }
        let t = Task { await self.readCharacters() }
        preparing = t
        await t.value
    }

    @ObservationIgnored private var preparing: Task<Void, Never>?

    private func readCharacters() async {
        if thumb == nil {
            let photo = self.photo
            thumb = await Task.detached(priority: .userInitiated) { ImageTools.resized(photo, maxSide: 240, opaque: true) }.value
        }
        guard !prepared else { return }
        if !isPreview { page = await PageReader.read(photo) }
        prepared = true
        guard page.hasHan else {
            noText = true
            phase = .ready
            return
        }
        if !page.heading.isEmpty, !titleChosen { bookTitle = page.heading }
        decideDestination()
    }

    /// The shelf and where the book used last ended (the first page of a scan decides where its words go).
    func loadShelf() async {
        guard !isPreview else { return }
        books = await PageWordsAPI.books()
        if let last = Self.lastBookId {
            lastTail = await BookStore.numberedEntries(last).max { $0.position < $1.position }
        }
        decideDestination()
    }

    /// The page's first read (its turn in the scan).
    func readPage() async {
        await prepare()
        guard page.hasHan, phase == .waiting else { return }
        await read(from: 0)
    }

    /// Today's free words ran out on an earlier page: this one is not read (「続きは明日」).
    func markLimit() {
        guard phase == .waiting else { return }
        limitReached = true
        next = 0
        phase = .ready
    }

    /// The last numbered word of the book used last (where a page that goes on from it starts).
    private var lastTail: Book.Entry?

    /// The page goes on from the book used last (owner 2026-12-06: 「続けて取った場合は同じ単語帳として認識して…数字が連続
    /// している場合など」): the lesson it names is that book's or the next, its numbers follow that book's last ones, or
    /// — nothing on the page to tell — it was taken soon after the last page went in.
    private func continuesLastBook() -> Bool {
        let inARow = Self.lastAddedAt.map { Date().timeIntervalSince($0) < 30 * 60 } ?? false
        let reached = BookOrder.split(lastTail?.section).lesson
        if let lesson = BookOrder.lesson(in: aiTitle) ?? BookOrder.runningHeadLesson(page), let reached {
            return lesson == reached || lesson == BookOrder.nextLesson(reached)
        }
        let numbers = words.compactMap { BookOrder.number($0.number) }
        if let first = numbers.min(), let tail = lastTail?.number {
            return (first > tail && first - tail <= 3) || (first <= 3 && inARow)
        }
        return inARow
    }

    /// The book this page goes into, unless the learner chose one (owner 2026-12-06): the book its title names, a new
    /// book for another number of the same series, else the book used last time (`BookMatch`).
    func decideDestination() {
        guard !destinationChosen, !isPreview else { return }
        let titles = [aiTitle, page.heading].compactMap { $0 }.filter { !$0.isEmpty }
        let shelf = books.map { BookMatch.Shelf(id: $0.id, title: $0.title) }
        switch BookMatch.choose(titles: titles, books: shelf, last: Self.lastBookId) {
        case .matched(let id)?, .last(let id)?:
            bookId = id
        case .series(let t)?:
            // Another number of the series — or the running head's number misread (5-1 as 5-l): a page that goes on
            // from the last book stays in it.
            if let last = Self.lastBookId, books.contains(where: { $0.id == last }), continuesLastBook() {
                bookId = last
            } else {
                bookId = nil
                if !titleChosen { bookTitle = String(t.prefix(40)) }
            }
        case .new(let t)?:
            bookId = nil
            if !titleChosen { bookTitle = String(t.prefix(40)) }
        case nil:
            break
        }
    }

    /// When the last words went into a book, for this account (pages taken in a row go to the same book).
    static var lastAddedAt: Date? {
        get {
            guard let uid = SupabaseClient.shared.userId else { return nil }
            return UserDefaults.standard.object(forKey: "textscan.lastAt.\(uid)") as? Date
        }
        set {
            guard let uid = SupabaseClient.shared.userId else { return }
            UserDefaults.standard.set(newValue, forKey: "textscan.lastAt.\(uid)")
        }
    }

    /// The learner's own choice in 保存先: a book on the shelf, or a new one (nil).
    func choose(bookId: String?) {
        destinationChosen = true
        self.bookId = bookId
    }

    /// The book the last words went into, for this account (the next page goes there unless its title says otherwise).
    static var lastBookId: String? {
        get { SupabaseClient.shared.userId.flatMap { UserDefaults.standard.string(forKey: "textscan.lastBook.\($0)") } }
        set {
            guard let uid = SupabaseClient.shared.userId else { return }
            UserDefaults.standard.set(newValue, forKey: "textscan.lastBook.\(uid)")
        }
    }

    func readMore() {
        guard phase != .reading, let next, !limitReached else { return }
        let examples = readingExamples
        task = Task { await read(from: next, examples: examples) }
    }

    /// 「例文の言葉も読む」: a vocabulary list's example sentences, from the top of the page, after its headwords.
    func readExamples() {
        guard phase != .reading, isList, !examplesRead, !limitReached else { return }
        examplesRead = true
        task = Task { await read(from: 0, examples: true) }
    }

    func retry() {
        guard phase != .reading else { return }
        let examples = readingExamples
        task = Task { await read(from: readFrom, examples: examples) }
    }

    /// The learner pressed the photo at `point` (its unit square; `radius`: how far from a character a finger may land,
    /// in the photo's height): a word in the list there is ticked or unticked; a character not in the list yet is read as
    /// a word of its own and added, ticked (owner 2026-11-30: 「文字は認識しといてユーザーがタップしたらそれをスキャンする」).
    func press(at point: CGPoint, radius: CGFloat) {
        guard phase == .ready, looking == nil,
              let i = page.index(near: point, radius: radius, aspect: photoAspect) else { return }
        if let w = word(covering: i) {
            toggle(w)
            return
        }
        guard page.isHan(at: i) else { return }
        Task {
            switch await lookUp(i..<(i + 1)) {
            case .limit: showTapNotice(L("今日読める60語を読みました"))
            case .none, .failed: showTapNotice(L("読めませんでした。もう一度押してください"))
            case .added, .already: break
            }
        }
    }

    /// The photo's width over its height (distances on it count alike across and down).
    var photoAspect: CGFloat { photo.size.width / max(1, photo.size.height) }

    /// The word in the list written at `i` on the page.
    func word(covering i: Int) -> PageWord? {
        words.first { $0.at >= 0 && $0.at <= i && i < $0.at + $0.length }
    }

    enum LookUp: Equatable {
        /// Read and added to the list, ticked.
        case added(PageWord)
        /// Already in the list (ticked now).
        case already(PageWord)
        /// No word there (the AI answered none, or a word off the characters).
        case none
        /// Today's free words are used up.
        case limit
        case failed
    }

    /// 「囲んで調べる」 and a press: the characters `range` (on one line of the page) read as one word. One character is
    /// read with its whole line round it (the word it is part of, owner 2026-11-30); characters drawn round are read on
    /// their own (the word is what was drawn round), centred on their middle character.
    func lookUp(_ range: Range<Int>) async -> LookUp {
        guard phase == .ready, looking == nil, !range.isEmpty else { return .failed }
        if let w = words.first(where: { $0.at == range.lowerBound && $0.length == range.count }) ?? (range.count == 1 ? word(covering: range.lowerBound) : nil) {
            picked.insert(w.headword)
            Haptics.selection()
            return .already(w)
        }
        guard !limitReached else { return .limit }
        Haptics.selection()
        looking = range
        defer { looking = nil }
        let line = page.lineRange(around: range.lowerBound)
        let window = range.count == 1 ? line : max(line.lowerBound, range.lowerBound)..<min(line.upperBound, range.upperBound)
        guard !window.isEmpty else { return .none }
        let at = range.count == 1 ? range.lowerBound : window.lowerBound + (window.count - 1) / 2
        let skip = words.map(\.headword)
        var result: LookUp = .none
        do {
            for try await ev in PageWordsAPI.read(text: page.text, from: window.lowerBound, skip: skip, tap: (at: at, line: window)) {
                switch ev {
                case .word(var w):
                    if let existing = words.first(where: { $0.headword == w.headword }) {
                        picked.insert(existing.headword)
                        result = .already(existing)
                        continue
                    }
                    w.tapped = true
                    words.append(w)
                    picked.insert(w.headword)
                    result = .added(w)
                case .done(_, _, let l, _):
                    left = l
                default:
                    break
                }
            }
        } catch APIError.limit(_) {
            limitReached = true
            return .limit
        } catch {
            return .failed
        }
        if case .added = result { Haptics.success() }
        return result
    }

    private func showTapNotice(_ text: String) {
        tapNotice = text
        Task {
            try? await Task.sleep(for: .seconds(2.2))
            if tapNotice == text { tapNotice = nil }
        }
    }

    func cancel() { task?.cancel() }

    /// The word on its way waits its turn (`revealGap` after the last), then joins the list and plays its note.
    private func reveal(_ w: PageWord) async -> Bool {
        if let last = lastReveal {
            let wait = Self.revealGap - (ContinuousClock.now - last)
            if wait > .zero { try? await Task.sleep(for: wait) }
        }
        guard !Task.isCancelled else { return false }
        // Another page of the scan may have found it meanwhile.
        guard !words.contains(where: { $0.headword == w.headword }), !others().contains(w.headword) else { return true }
        lastReveal = .now
        words.append(w)
        lastWord = w
        // Names are ticked too (owner 2026-12-06: 「固有名詞も、必ず選択して」 — 巴塞隆納 is a word of the lesson).
        if !owned(w.headword) { picked.insert(w.headword) }
        onReveal?(w, readCount)
        readCount += 1
        return true
    }

    /// Where the words come from: the server, or (the UI previews) a script.
    private func stream(from: Int, examples: Bool) -> AsyncThrowingStream<PageWordEvent, Error> {
        #if DEBUG
        if let script { return Self.scripted(script) }
        #endif
        return PageWordsAPI.read(text: page.text, from: from, skip: words.map(\.headword) + others(), examples: examples)
    }

    private func read(from: Int, examples: Bool = false) async {
        readFrom = from
        readingExamples = examples
        readCount = 0
        lastReveal = nil
        phase = .reading
        next = nil
        var failure: String?
        do {
            for try await ev in stream(from: from, examples: examples) {
                switch ev {
                case .word(var w):
                    guard !words.contains(where: { $0.headword == w.headword }) else { continue }
                    // A numbered headword where its number is printed, not in the example of the word before.
                    if let n = BookOrder.number(w.number), let place = page.numberedPlace(of: w.headword, number: n) {
                        w.at = place
                    }
                    guard await reveal(w) else { return }
                case .title(let t):
                    // The lesson's title as the AI read it (the running head is small: OCR read 傳統與現代 第四課 as
                    // 得統典現代 第均理, owner 2026-11-30) — unless the learner named the book or chose where it goes.
                    aiTitle = t
                    if !titleChosen, bookId == nil { bookTitle = String(t.prefix(40)) }
                    decideDestination()
                case .done(let n, _, let l, let list):
                    next = n
                    left = l
                    limitReached = l == 0 && n != nil
                    if list, !examples { isList = true }
                    // The page's numbers are known now: whether it goes on from the last book.
                    decideDestination()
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
        lastWord = nil
        if let failure, words.isEmpty {
            phase = .failed(failure)
        } else {
            // The chord and the feel of a finished scan are the session's (`TextScanSession`).
            phase = .ready
        }
    }

    func toggle(_ w: PageWord) {
        guard phase != .reading, phase != .saving else { return }
        if picked.contains(w.headword) { picked.remove(w.headword) } else { picked.insert(w.headword) }
        Haptics.selection()
    }

    /// Every word ticked but those already in the dex (all of them when every word is in the dex).
    func pickAll() {
        guard phase == .ready else { return }
        picked = Set(words.filter { !owned($0.headword) }.map(\.headword))
        if picked.isEmpty { picked = Set(words.map(\.headword)) }
    }

    func pickNone() {
        guard phase == .ready else { return }
        picked.removeAll()
    }

    /// 「すべて選択」 / 「選択を解除」 (dex words are left out of 「すべて選択」, as at first).
    func toggleAll() {
        guard phase != .reading else { return }
        if pickedCount > 0 {
            picked.removeAll()
        } else {
            picked = Set(words.filter { !owned($0.headword) }.map(\.headword))
            if picked.isEmpty { picked = Set(words.map(\.headword)) }
        }
        Haptics.selection()
    }

    /// Where this page's words go: the book chosen, or the new one this page makes (its id made once and kept, so trying
    /// again after a failure adds to the same book). The scan's other pages go where its first page goes.
    var saveTarget: String { bookId ?? newBookId }

    /// The words chosen on this page.
    var chosen: [PageWord] { words.filter { picked.contains($0.headword) } }

    /// 「n語を単語帳に追加」: this page's chosen words into the book `target` named `title` (the scan's first page's).
    func add(into target: String? = nil, title: String? = nil) async -> Bool {
        let chosen = self.chosen
        guard !chosen.isEmpty, phase == .ready else { return false }
        phase = .saving
        var crops: [String: UIImage] = [:]
        for w in chosen { if let c = PageWordsAPI.crop(photo, page: page, word: w) { crops[w.headword] = c } }
        do {
            let target = target ?? saveTarget
            let name = title ?? (bookTitle.isEmpty ? Self.defaultTitle() : bookTitle)
            let added = try await PageWordsAPI.add(words: chosen, crops: crops, bookId: target, title: name)
            // The textbook's numbers and the parts they count in (owner 2026-12-01: 番号順に並べて), kept before the
            // shelf reads the book again.
            await saveNumbers(chosen, added: added)
            saved = (added.book.id, added.entries.map(\.stickerId))
            Self.lastBookId = added.book.id
            Self.lastAddedAt = Date()
            // The page stays on this phone for the review on the page (never uploaded).
            let (photo, page) = (self.photo, self.page)
            let pairs = added.entries.map { (stickerId: $0.stickerId, headword: $0.headword) }
            if !isPreview {
                Task { await PageStore.shared.save(photo: photo, page: page, words: chosen, added: pairs, bookId: added.book.id) }
            }
            phase = .saved(added.entries.count)
            // B (owner 2026-11-29): the added words get their pictures one after another (Pro; the server skips words
            // that already have one, at no cost).
            WordPictures.shared.makeAll(chosen.map {
                WordPictures.Job(headword: $0.headword, pinyin: $0.pinyin, meaning: $0.meaning.isEmpty ? $0.headword : $0.meaning, sentence: nil)
            })
            // The feel and the sound are the burst's (`BookAddedBurst`).
            return true
        } catch {
            phase = .ready
            failureNotice = SaveFailure.message(for: error)
            Haptics.warning()
            return false
        }
    }

    /// Each numbered word's number and part: the heading before it on the page (引言, 課文一…), else the part the
    /// words before it reached — on this page, or the book's last numbered word for a page that goes on from another.
    private func saveNumbers(_ chosen: [PageWord], added: PageWordsAPI.Added) async {
        let byHead = Dictionary(added.entries.map { ($0.headword, $0.stickerId) }, uniquingKeysWith: { a, _ in a })
        let numbered = chosen.filter { BookOrder.number($0.number) != nil && byHead[$0.headword] != nil }
            .sorted { ($0.at < 0 ? Int.max : $0.at) < ($1.at < 0 ? Int.max : $1.at) }
        guard !numbered.isEmpty else { return }
        let before = await BookStore.numberedEntries(added.book.id)
        let last = before.filter { !added.entries.map(\.stickerId).contains($0.stickerId) }.max { $0.position < $1.position }
        var current = BookOrder.split(last?.section).part
        var items: [String: (number: Int, section: String?)] = [:]
        for w in numbered {
            guard let n = BookOrder.number(w.number), let sticker = byHead[w.headword] else { continue }
            if let s = BookOrder.section(in: page.text, before: w.at) {
                current = s
            } else if let next = BookOrder.headings(in: page.text).first(where: { $0.at > w.at }),
                      let before = BookOrder.partBefore(next.label) {
                // Above the page's first heading (課文一): the part before it (引言), whose small tab the camera may
                // not have read.
                current = before
            }
            items[sticker] = (n, current)
        }
        // The lesson (owner 2026-12-06: 4課 and 5課 of one volume in one book): the one the page names (the AI's title
        // of it, its running head), else the one the book had reached — or the next one when this page's parts start
        // again where that lesson already has them (第五課's 引言 01 after 第四課's).
        var lesson = BookOrder.lesson(in: aiTitle) ?? BookOrder.runningHeadLesson(page)
        if lesson == nil, let reached = BookOrder.split(last?.section).lesson {
            let others = Set(before.filter { e in !items.keys.contains(e.stickerId) && BookOrder.split(e.section).lesson == reached }
                .map { "\(BookOrder.split($0.section).part ?? "")#\($0.number ?? 0)" })
            let again = items.values.filter { others.contains("\($0.section ?? "")#\($0.number)") }.count
            lesson = again >= max(2, (items.count + 1) / 2) ? BookOrder.nextLesson(reached) : reached
        }
        if let lesson {
            for (k, v) in items { items[k] = (v.number, BookOrder.joined(lesson: lesson, part: v.section)) }
        }
        await BookStore.saveNumbers(added.book.id, items)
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
        m.prepared = true
        m.thumb = ImageTools.resized(m.photo, maxSide: 240, opaque: true)
        // Fitted to the drawn page's ink, as `PageReader` fits a photographed page's boxes.
        m.page = page.fitted(to: PageInk.makeNow(m.photo))
        m.words = words
        m.readCount = words.count
        m.picked = Set(words.filter { !owned.contains($0.headword) }.map(\.headword))
        m.phase = reading ? .reading : .ready
        m.next = next
        if !page.heading.isEmpty { m.bookTitle = page.heading }
        return m
    }

    /// The words the UI previews' server sends for this page (nil: the real server).
    @ObservationIgnored var script: [PageWord]?

    /// A page of the UI previews: its characters known (drawn, not read by Vision — on the simulator Vision takes a
    /// minute), its words sent by `script` as the server sends them, one by one.
    /// `thumb` given: `page` is already fitted to the photo's ink and `thumb` is its small copy (`DemoScan.prepare`).
    static func scripted(photo: UIImage, page: PageText, words: [PageWord], owned: Set<String> = [],
                         thumb: UIImage? = nil) -> TextScanModel {
        let m = TextScanModel(photo: photo, owned: { owned.contains($0) })
        m.isPreview = true
        m.prepared = true
        if let thumb {
            m.thumb = thumb
            m.page = page
        } else {
            m.thumb = ImageTools.resized(m.photo, maxSide: 240, opaque: true)
            m.page = page.fitted(to: PageInk.makeNow(m.photo))
        }
        m.script = words
        if !page.heading.isEmpty { m.bookTitle = page.heading }
        return m
    }

    /// The script's words as the server's stream: a word every 0.15 s (faster than they are shown), then the end.
    private static func scripted(_ words: [PageWord]) -> AsyncThrowingStream<PageWordEvent, Error> {
        AsyncThrowingStream { c in
            let task = Task {
                try? await Task.sleep(for: .milliseconds(400))
                for w in words {
                    guard !Task.isCancelled else { break }
                    c.yield(.word(w))
                    try? await Task.sleep(for: .milliseconds(150))
                }
                c.yield(.done(next: nil, count: words.count, left: nil, list: false))
                c.finish()
            }
            c.onTermination = { _ in task.cancel() }
        }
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
