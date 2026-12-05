import UIKit

/// The photographed pages of the wordbooks, kept **on this phone only** (owner 2026-11-28: 頁全体の写真はサーバーに上げない).
/// The review on the page (③, owner 2026-11-29: B 撮った頁で) hides a word where it stands on its page and shows it
/// again once answered, so each page keeps where its words are. A word whose page is not on this phone (another phone,
/// a sign-out) is reviewed with the characters cut from it, which are on the server.
///
/// Files: Application Support/pages/<account>/<page id>.jpg and .json. Gone at sign-out and when their book is deleted.
nonisolated struct StoredPage: Codable, Sendable, Equatable {
    struct Word: Codable, Sendable, Equatable {
        let stickerId: String
        let headword: String
        /// The word's marks on the page, one per line it crosses (the photo's unit square, origin top left).
        let boxes: [CGRect]
    }

    let id: String
    /// The book the page was read into (changed when the book is put into another, `PageStore.moveBook`).
    var bookId: String
    let createdAt: Date
    /// The photo's size in pixels (its aspect ratio for the layout before the picture is read).
    let width: Int
    let height: Int
    var words: [Word]

    func word(_ stickerId: String) -> Word? { words.first { $0.stickerId == stickerId } }
}

@Observable
final class PageStore {
    static let shared = PageStore()

    /// Each page's description, by page id (read once per account).
    private(set) var pages: [String: StoredPage] = [:]
    @ObservationIgnored private var loadedFor: String?

    nonisolated static func dir(_ uid: String) -> URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("pages", isDirectory: true)
            .appendingPathComponent(uid, isDirectory: true)
    }

    /// The page a word was read on (the newest, when it was read on more than one).
    func page(for stickerId: String) -> StoredPage? {
        loadIfNeeded()
        return pages.values.filter { $0.word(stickerId) != nil }.max { $0.createdAt < $1.createdAt }
    }

    func pages(in bookId: String) -> [StoredPage] {
        loadIfNeeded()
        return pages.values.filter { $0.bookId == bookId }.sorted { $0.createdAt < $1.createdAt }
    }

    /// The page's photo, read from this phone.
    func image(_ page: StoredPage) async -> UIImage? {
        if let shown = previewImages[page.id] { return shown }
        guard let uid = SupabaseClient.shared.userId else { return nil }
        let url = Self.dir(uid).appendingPathComponent("\(page.id).jpg")
        return await Task.detached(priority: .userInitiated) { UIImage(contentsOfFile: url.path) }.value
    }

    /// Keeps a page just added to a book: its photo (at most 2000 px) and where each added word is on it.
    func save(photo: UIImage, page: PageText, words: [PageWord], added: [(stickerId: String, headword: String)],
              bookId: String) async {
        guard let uid = SupabaseClient.shared.userId else { return }
        let byHead = Dictionary(words.map { ($0.headword, $0) }, uniquingKeysWith: { a, _ in a })
        let list: [StoredPage.Word] = added.compactMap { a in
            guard let w = byHead[a.headword] else { return nil }
            let boxes = page.lineBoxes(at: w.at, length: w.length)
            return boxes.isEmpty ? nil : StoredPage.Word(stickerId: a.stickerId, headword: a.headword, boxes: boxes)
        }
        guard !list.isEmpty else { return }
        let id = UUID().uuidString.lowercased()
        let dir = Self.dir(uid)
        let stored = await Task.detached(priority: .utility) { () -> StoredPage? in
            let image = ImageTools.resized(photo, maxSide: 2000, opaque: true)
            guard let jpeg = image.jpegData(compressionQuality: 0.8) else { return nil }
            let pixels = CGSize(width: image.size.width * image.scale, height: image.size.height * image.scale)
            let p = StoredPage(id: id, bookId: bookId, createdAt: Date(), width: Int(pixels.width), height: Int(pixels.height),
                               words: list)
            do {
                try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
                try jpeg.write(to: dir.appendingPathComponent("\(id).jpg"), options: [.atomic, .completeFileProtection])
                try JSONEncoder().encode(p).write(to: dir.appendingPathComponent("\(id).json"), options: [.atomic])
                return p
            } catch {
                return nil
            }
        }.value
        guard let stored, SupabaseClient.shared.userId == uid else { return }
        loadIfNeeded()
        pages[stored.id] = stored
    }

    /// A book was deleted: its pages go too.
    func removeBook(_ bookId: String) {
        guard let uid = SupabaseClient.shared.userId else { return }
        loadIfNeeded()
        for p in pages.values where p.bookId == bookId {
            let dir = Self.dir(uid)
            try? FileManager.default.removeItem(at: dir.appendingPathComponent("\(p.id).jpg"))
            try? FileManager.default.removeItem(at: dir.appendingPathComponent("\(p.id).json"))
            pages[p.id] = nil
        }
    }

    /// A book put into another (「ほかの単語帳にまとめる」): its pages go with its words, so its review on the page and the
    /// numbers read again from the page keep working in the other book.
    func moveBook(_ from: String, to: String) {
        guard let uid = SupabaseClient.shared.userId else { return }
        loadIfNeeded()
        let dir = Self.dir(uid)
        for (id, p) in pages where p.bookId == from {
            var q = p
            q.bookId = to
            pages[id] = q
            guard previewImages[id] == nil, let data = try? JSONEncoder().encode(q) else { continue }
            try? data.write(to: dir.appendingPathComponent("\(id).json"), options: [.atomic])
        }
    }

    /// Words taken out of a book are no longer looked for on its pages.
    func forget(stickerIds: Set<String>) {
        for (id, p) in pages {
            var q = p
            q.words.removeAll { stickerIds.contains($0.stickerId) }
            if q.words != p.words { pages[id] = q }
        }
    }

    /// Sign-out: nothing of the account stays (the files are removed for every account on this phone).
    func reset() {
        pages = [:]
        loadedFor = nil
        let root = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("pages", isDirectory: true)
        try? FileManager.default.removeItem(at: root)
    }

    /// Pages shown by the UI previews (never on disk).
    @ObservationIgnored private var previewImages: [String: UIImage] = [:]

    #if DEBUG
    func preview(_ page: StoredPage, image: UIImage) {
        loadIfNeeded()
        pages[page.id] = page
        previewImages[page.id] = image
    }
    #endif

    private func loadIfNeeded() {
        let uid = SupabaseClient.shared.userId
        guard loadedFor != uid else { return }
        loadedFor = uid
        pages = [:]
        guard let uid else { return }
        let dir = Self.dir(uid)
        guard let files = try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) else { return }
        for f in files where f.pathExtension == "json" {
            if let data = try? Data(contentsOf: f), let p = try? JSONDecoder().decode(StoredPage.self, from: data) {
                pages[p.id] = p
            }
        }
    }
}
