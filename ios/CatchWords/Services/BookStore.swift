import UIKit

/// The learner's wordbooks (the 単語帳 side of the 図鑑 tab). Books and their entries are read straight from the tables
/// (owner-only rows, like the dex's stickers); the words themselves are stickers the dex store reads and explains
/// (`DexStore.loadBookWords`), so a word opened from a book is the same page as any word.
@Observable
final class BookStore {
    private(set) var books: [Book] = []
    private(set) var hasLoaded = false
    private(set) var isLoading = false
    private(set) var loadError: String?
    /// The account the books were read for (a sign-out or another account reads again).
    @ObservationIgnored private var loadedFor: String?
    private let client = SupabaseClient.shared

    func book(_ id: String) -> Book? { books.first { $0.id == id } }

    /// Reads the books when they have not been read for this account yet (or `force`).
    func load(force: Bool = false) async {
        guard !isPreview else { return }
        let uid = client.userId
        guard force || !hasLoaded || loadedFor != uid else { return }
        guard uid != nil else {
            books = []
            hasLoaded = true
            loadedFor = nil
            return
        }
        isLoading = true
        defer { isLoading = false }
        do {
            let rows = try await client.restAll(
                "books?select=id,title,cover_path,cover_color,exam_date,created_at,updated_at,book_entries(sticker_id,crop_path,position)&order=updated_at.desc,id.desc",
                as: Book.self, decoder: SupabaseDate.decoder, pageSize: 200, maxPages: 5
            )
            guard client.userId == uid, !isPreview else { return }
            books = rows
            loadedFor = uid
            loadError = nil
            hasLoaded = true
        } catch {
            loadError = (error as? LocalizedError)?.errorDescription ?? L("単語帳を読み込めませんでした。")
            hasLoaded = true
        }
    }

    /// How the book's words stand (the shelf's 覚えた割合 and 今日の復習).
    func progress(_ book: Book, dex: DexStore, now: Date = Date()) -> BookProgress {
        var p = BookProgress(words: 0, learned: 0, due: 0)
        for id in Set(book.stickerIds) where !dex.bookWordsDeleted.contains(id) {
            p.words += 1
            guard let r = dex.reviews[id] else { continue }
            if let due = r.dueAt, due <= now { p.due += 1 }
            let memory = MemoryMath.percent(intervalDays: r.intervalDays, ease: r.ease, last: r.lastReviewedAt, now: now)
            if r.lastReviewedAt != nil, r.intervalDays >= BookProgress.learnedInterval, memory >= BookProgress.learnedMemory {
                p.learned += 1
            }
        }
        return p
    }

    // MARK: Changes

    struct Updated: Decodable {
        let id: String
        let title: String
        let coverPath: String?
        let coverColor: String?
        let examDay: String?
        enum CodingKeys: String, CodingKey {
            case id, title, coverPath = "cover_path", coverColor = "cover_color", examDay = "exam_date"
        }
    }

    /// Renames the book, changes its cover or its 聽寫の日 (`updateBook`). Shown at once; put back if the server says no.
    /// Every change answers nil when it went through, else what to tell the learner.
    @discardableResult
    func update(_ id: String, title: String? = nil, coverPath: String?? = nil, coverColor: String?? = nil,
                examDay: String?? = nil) async -> String? {
        guard let i = books.firstIndex(where: { $0.id == id }) else { return nil }
        let before = books[i]
        var data: [String: Any] = ["id": id]
        if let title { data["title"] = title; books[i].title = title }
        if let coverPath { data["cover_path"] = coverPath ?? NSNull(); books[i].coverPath = coverPath }
        if let coverColor { data["cover_color"] = coverColor ?? NSNull(); books[i].coverColor = coverColor }
        if let examDay { data["exam_date"] = examDay ?? NSNull(); books[i].examDay = examDay }
        do {
            let saved = try await NativeAPI.call("updateBook", data, as: Updated.self, timeout: 20)
            if let j = books.firstIndex(where: { $0.id == id }) {
                books[j].title = saved.title
                books[j].coverPath = saved.coverPath
                books[j].coverColor = saved.coverColor
                books[j].examDay = saved.examDay
                books[j].updatedAt = Date()
            }
            return nil
        } catch {
            if let j = books.firstIndex(where: { $0.id == id }) { books[j] = before }
            return SaveFailure.message(for: error)
        }
    }

    /// The learner's photo as the cover: uploaded to their own folder, then set (the old one is removed by the server).
    func setCover(_ id: String, photo: UIImage) async -> String? {
        guard let uid = client.userId else { return SaveFailure.message(for: APIError.unauthorized) }
        let image = ImageTools.resized(photo, maxSide: 1200, opaque: true)
        guard let jpeg = image.jpegData(compressionQuality: 0.82) else { return SaveFailure.message(for: APIError.decoding) }
        let path = "\(uid)/book-\(id.prefix(8))-\(Int(Date().timeIntervalSince1970 * 1000)).jpg"
        do {
            try await client.upload(jpeg, path: path)
        } catch {
            return SaveFailure.message(for: error)
        }
        ImageCache.shared.store(image, for: path)
        return await update(id, coverPath: .some(path))
    }

    /// Deletes the book. Words only it had (read from a page, never photographed) go with it; dex words stay.
    func delete(_ id: String) async -> String? {
        guard let i = books.firstIndex(where: { $0.id == id }) else { return nil }
        let gone = books.remove(at: i)
        do {
            _ = try await NativeAPI.call("deleteBook", ["id": id], timeout: 30)
            PageStore.shared.removeBook(id)
            return nil
        } catch {
            books.insert(gone, at: min(i, books.count))
            return SaveFailure.message(for: error)
        }
    }

    /// Takes words out of the book (the same clean-up as deleting it, for these words).
    func remove(_ stickerIds: [String], from id: String) async -> String? {
        guard let i = books.firstIndex(where: { $0.id == id }), !stickerIds.isEmpty else { return nil }
        let before = books[i]
        let out = Set(stickerIds)
        books[i].entries.removeAll { out.contains($0.stickerId) }
        do {
            _ = try await NativeAPI.call("removeBookWords", ["book_id": id, "sticker_ids": stickerIds], timeout: 30)
            PageStore.shared.forget(stickerIds: out)
            return nil
        } catch {
            if let j = books.firstIndex(where: { $0.id == id }) { books[j] = before }
            return SaveFailure.message(for: error)
        }
    }

    /// A word deleted from its own page: out of every book on this phone (the server's rows went with the sticker).
    func forget(stickerId: String) {
        for i in books.indices { books[i].entries.removeAll { $0.stickerId == stickerId } }
    }

    func reset() {
        books = []
        hasLoaded = false
        loadedFor = nil
        loadError = nil
    }

    /// Fixed books are shown (the UI previews): never read over.
    @ObservationIgnored private var isPreview = false

    #if DEBUG
    /// Fixed books for the UI previews (`BooksPreview`).
    func preview(_ list: [Book]) {
        isPreview = true
        books = list
        hasLoaded = true
        loadedFor = client.userId
    }
    #endif
}
