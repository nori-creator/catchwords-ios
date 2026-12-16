import QuartzCore
import UIKit

/// 連続スキャン (owner 2026-12-06: 「ページをかざしたら、写真を読み込むことができて、連続して読み込んで、裏で、単語を抽出する…
/// ユーザーが1枚ずつ写真を撮って待つ必要がないような状態」, 案 X 「いつも連続」): the pages taken in one go in the camera's
/// 文字 mode. Each page is read on this phone as it is taken (Vision), checked against the pages already taken (the same
/// page held up again is dropped, `PageSimilarity`), then read for its words in its turn, one page after another, while
/// the camera takes the next. The camera shows how many words have been found; 完了 (or the pile of pages) opens the
/// review, where every page's words are chosen and added in one go — all into the book the first page goes to.
@Observable
final class TextScanSession {
    struct Notice: Equatable {
        let id = UUID()
        let text: String
    }

    /// What `addAll` put into the book (the burst and the camera's note show it).
    struct Saved {
        let bookId: String
        let title: String
        let words: [String]
        let stickerIds: [String]
    }

    private(set) var pages: [TextScanModel] = []
    /// The page on show in the review (nil: the one being read, else the last).
    var selectedId: UUID?
    /// 「この頁はもう読み込みました」/「文字が見つかりませんでした」 for a moment over the camera.
    private(set) var notice: Notice?
    /// The last page taken had no characters and none is left: the review offers 写真 instead.
    private(set) var lastNoText = false
    private(set) var saving = false
    /// The last save's failure, under the add button until the next try.
    private(set) var failureNotice: String?
    /// Pages being read on this phone (Vision) before their turn.
    private(set) var preparing = 0

    /// Whether a word is in the dex already (shown 「図鑑にある」, not ticked) — set by the camera, which knows the dex.
    @ObservationIgnored var owned: (String) -> Bool = { _ in false }
    @ObservationIgnored private var queue: [TextScanModel] = []
    @ObservationIgnored private var runner: Task<Void, Never>?
    @ObservationIgnored private var lastTap: Double = 0
    @ObservationIgnored private var foundThisRun = 0

    init() {}

    // MARK: What the screens read

    var isEmpty: Bool { pages.isEmpty }
    /// The words found so far, on every page (the camera's 「見つけた言葉 n」).
    var found: Int { pages.reduce(0) { $0 + $1.words.count } }
    var pickedCount: Int { pages.reduce(0) { $0 + $1.pickedCount } }
    /// A page is being read, or waits its turn.
    var isReading: Bool { preparing > 0 || pages.contains { $0.phase == .reading || $0.phase == .waiting } }
    /// The first page: where the scan's words go (`TextScanModel.decideDestination`).
    var lead: TextScanModel? { pages.first }
    /// The page whose words are coming in now.
    var reading: TextScanModel? { pages.first { $0.phase == .reading } }
    /// The page on show in the review.
    var selected: TextScanModel? { pages.first { $0.id == selectedId } ?? reading ?? pages.last }
    var limitReached: Bool { pages.contains { $0.limitReached } }
    var destinationName: String { lead?.destinationName ?? TextScanModel.defaultTitle() }

    func index(of page: TextScanModel) -> Int? { pages.firstIndex { $0 === page } }

    // MARK: Taking pages

    /// A page taken (by itself, by the shutter, or from the photo library).
    @discardableResult
    func take(_ photo: UIImage) -> TextScanModel {
        let owned = self.owned
        let page = TextScanModel(photo: photo, owned: { owned($0) })
        add(page)
        return page
    }

    /// A page made elsewhere (the UI previews' drawn pages).
    func add(_ page: TextScanModel) {
        page.others = { [weak self, weak page] in self?.headwords(besides: page) ?? [] }
        page.onReveal = { [weak self] _, i in self?.revealed(i) }
        pages.append(page)
        lastNoText = false
        failureNotice = nil
        if pages.count == 1 { Task { await page.loadShelf() } }
        preparing += 1
        Task {
            await page.prepare()
            preparing -= 1
            guard pages.contains(where: { $0 === page }) else { return }
            if page.noText {
                drop(page)
                lastNoText = pages.isEmpty
                say(L("文字が見つかりませんでした"))
                return
            }
            if pages.contains(where: { $0 !== page && $0.prepared && PageSimilarity.same($0.page.text, page.page.text) }) {
                drop(page)
                say(L("この頁はもう読み込みました"))
                return
            }
            queue.append(page)
            run()
        }
    }

    /// 「この頁を外す」.
    func remove(_ page: TextScanModel) {
        drop(page)
        Haptics.selection()
    }

    /// Everything taken is let go (the words were added).
    func clear() {
        runner?.cancel()
        runner = nil
        queue = []
        pages = []
        selectedId = nil
        lastNoText = false
        failureNotice = nil
    }

    private func drop(_ page: TextScanModel) {
        let wasLead = page === lead
        let wasReading = page.phase == .reading
        pages.removeAll { $0 === page }
        queue.removeAll { $0 === page }
        if selectedId == page.id { selectedId = nil }
        if wasReading {
            runner?.cancel()
            runner = nil
            run()
        }
        if wasLead, let next = lead { Task { await next.loadShelf() } }
    }

    private func headwords(besides page: TextScanModel?) -> [String] {
        pages.filter { $0 !== page }.flatMap { $0.words.map(\.headword) }
    }

    private func say(_ text: String) {
        let n = Notice(text: text)
        notice = n
        Haptics.warning()
        Task {
            try? await Task.sleep(for: .seconds(2.4))
            if notice == n { notice = nil }
        }
    }

    // MARK: Reading, one page after another

    private func run() {
        guard runner == nil, !queue.isEmpty else { return }
        foundThisRun = 0
        runner = Task { [weak self] in
            while true {
                guard let self, !Task.isCancelled, !self.queue.isEmpty else { break }
                let page = self.queue.removeFirst()
                // Today's free words ran out on a page before: the rest wait for tomorrow.
                if self.limitReached {
                    page.markLimit()
                    continue
                }
                await page.readPage()
            }
            guard let self, !Task.isCancelled else { return }
            self.runner = nil
            self.finished()
        }
    }

    /// A word came: its bell, one step higher each word of the page (「澄んだ粒」), and a light tap (at most one every 0.12 s).
    private func revealed(_ index: Int) {
        foundThisRun += 1
        SoundService.shared.scanWord(index)
        let now = CACurrentMediaTime()
        if now - lastTap >= 0.12 {
            lastTap = now
            Haptics.impact(.light, intensity: 0.55)
        }
    }

    /// Every page taken has been read: the bells as a chord, and the success tap.
    private func finished() {
        guard foundThisRun > 0 else { return }
        UITestTrace.log("scan done \(found) words on \(pages.count) pages")
        foundThisRun = 0
        SoundService.shared.scanDone()
        Haptics.success()
    }

    // MARK: The review

    /// 「すべて選択」/「選択を解除」 over every page.
    func toggleAll() {
        guard !isReading else { return }
        if pickedCount > 0 {
            for p in pages { p.pickNone() }
        } else {
            for p in pages { p.pickAll() }
        }
        Haptics.selection()
    }

    #if DEBUG
    /// The UI previews' review: pages already read (nothing is read on the phone or sent).
    static func preview(_ pages: [TextScanModel]) -> TextScanSession {
        let s = TextScanSession()
        for p in pages {
            p.others = { [weak s, weak p] in s?.headwords(besides: p) ?? [] }
        }
        s.pages = pages
        return s
    }
    #endif

    /// The chosen words of every page into one book — the first page's (its title, or the book it matched). A page that
    /// fails stops the save; the pages added before it stay added, and trying again adds the rest to the same book.
    func addAll() async -> Saved? {
        guard let lead, !saving, !isReading, pickedCount > 0 else { return nil }
        saving = true
        failureNotice = nil
        defer { saving = false }
        let target = lead.saveTarget
        let title = lead.bookTitle.isEmpty ? TextScanModel.defaultTitle() : lead.bookTitle
        let name = lead.destinationName
        for page in pages where page.phase == .ready && page.pickedCount > 0 {
            guard await page.add(into: target, title: title) else {
                failureNotice = page.failureNotice
                return nil
            }
        }
        var words: [String] = []
        var ids: [String] = []
        var bookId: String?
        for page in pages {
            guard case .saved = page.phase, let saved = page.saved else { continue }
            bookId = saved.bookId
            words += page.chosen.map(\.headword)
            ids += saved.stickerIds
        }
        guard let bookId else { return nil }
        return Saved(bookId: bookId, title: name, words: words, stickerIds: ids)
    }
}
