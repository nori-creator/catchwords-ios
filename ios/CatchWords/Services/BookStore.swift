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

    /// The books on the shelf: with 学習's course shown, the MTC volumes are the course's (owner 2026-12-10: 「今までの
    /// 本棚は他の単語帳などを追加したときに使う。mtcのものはコースに統合する」); otherwise every book.
    var shelfBooks: [Book] {
        guard StudyFeature.enabled else { return books }
        return books.filter { $0.courseVolume == nil }
    }

    /// The book that is the course's volume (its cover heads the volume in コース): the marked one, else one named so.
    func volumeBook(level: Int, part: Int) -> Book? {
        let all = books.filter { $0.courseVolume.map { $0.level == level && $0.part == part } ?? false }
        return all.first { $0.coverPath != nil } ?? all.first
    }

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
                "books?select=id,title,cover_path,cover_color,spine_path,exam_date,created_at,updated_at,course_level,course_part,book_entries(sticker_id,crop_path,position,number,section)&order=updated_at.desc,id.desc",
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
        let spinePath: String?
        let examDay: String?
        enum CodingKeys: String, CodingKey {
            case id, title, coverPath = "cover_path", coverColor = "cover_color", spinePath = "spine_path", examDay = "exam_date"
        }
    }

    /// Renames the book, changes its cover or its 聽寫の日 (`updateBook`). Shown at once; put back if the server says no.
    /// Every change answers nil when it went through, else what to tell the learner.
    @discardableResult
    func update(_ id: String, title: String? = nil, coverPath: String?? = nil, coverColor: String?? = nil,
                spinePath: String?? = nil, examDay: String?? = nil) async -> String? {
        guard let i = books.firstIndex(where: { $0.id == id }) else { return nil }
        let before = books[i]
        var data: [String: Any] = ["id": id]
        if let title { data["title"] = title; books[i].title = title }
        if let coverPath { data["cover_path"] = coverPath ?? NSNull(); books[i].coverPath = coverPath }
        if let coverColor { data["cover_color"] = coverColor ?? NSNull(); books[i].coverColor = coverColor }
        if let spinePath { data["spine_path"] = spinePath ?? NSNull(); books[i].spinePath = spinePath }
        if let examDay { data["exam_date"] = examDay ?? NSNull(); books[i].examDay = examDay }
        do {
            let saved = try await NativeAPI.call("updateBook", data, as: Updated.self, timeout: 20)
            if let j = books.firstIndex(where: { $0.id == id }) {
                books[j].title = saved.title
                books[j].coverPath = saved.coverPath
                books[j].coverColor = saved.coverColor
                // A server that does not know spines yet answers without one: the spine just set stays.
                if spinePath != nil || saved.spinePath != nil { books[j].spinePath = saved.spinePath }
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

    /// The learner's photo of the spine, straightened, as the book's spine on the shelf: uploaded to their own folder, then
    /// set (the old one is removed by the server). Its width over its length goes in the file's name (`SpineCrop`).
    func setSpine(_ id: String, photo: UIImage) async -> String? {
        guard let uid = client.userId else { return SaveFailure.message(for: APIError.unauthorized) }
        let image = ImageTools.resized(photo, maxSide: 1200, opaque: true)
        guard image.size.height > 0, let jpeg = image.jpegData(compressionQuality: 0.85) else {
            return SaveFailure.message(for: APIError.decoding)
        }
        let path = "\(uid)/" + SpineCrop.fileName(bookId: id, aspect: image.size.width / image.size.height)
        do {
            try await client.upload(jpeg, path: path)
        } catch {
            return SaveFailure.message(for: error)
        }
        ImageCache.shared.store(image, for: path)
        return await update(id, spinePath: .some(path))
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

    /// Puts words of one book into another (owner 2026-12-05: 「図鑑を単語帳を作った後に他の単語帳に統合するみたいな、
    /// その他の単語帳に追加し直すってボタンを作ってほしい…5-1 の単語帳に本当は入れるべきだった」). `stickerIds` nil:
    /// the whole book, which is gone afterwards.
    ///
    /// The words are added to `targetId` first — with their cut-out characters, printed numbers and parts
    /// (`BookOrder.moved`) — and only then taken out of `sourceId`: the server's clean-up after a book or its words go
    /// (`deleteBook`, `removeBookWords`) keeps a word, and its cut-out, that is still in another book, so nothing of a word
    /// is lost (its explanation, picture and reviews are the word's own and stay). A move that stops half-way leaves the
    /// words in both books; doing it again finishes it (words the target has are skipped). nil when it went through,
    /// else what to tell the learner.
    func move(_ stickerIds: [String]?, from sourceId: String, to targetId: String) async -> String? {
        guard sourceId != targetId, let uid = client.userId, let source = book(sourceId), let target = book(targetId) else {
            return nil
        }
        let wanted = Set(stickerIds ?? source.stickerIds)
        let moving = source.entries.filter { wanted.contains($0.stickerId) }
        guard !moving.isEmpty else { return nil }
        let whole = moving.count == source.entries.count
        let rows = BookOrder.moved(moving, into: target)
        if !rows.isEmpty {
            let body: [[String: Any]] = rows.map { e in
                [
                    "book_id": targetId, "user_id": uid, "sticker_id": e.stickerId,
                    "crop_path": e.cropPath ?? NSNull(), "position": e.position,
                    "number": e.number ?? NSNull(), "section": e.section ?? NSNull(),
                ]
            }
            do {
                for start in stride(from: 0, to: body.count, by: 200) {
                    _ = try await client.rest("POST", "book_entries?on_conflict=book_id,sticker_id",
                                              body: Array(body[start..<min(start + 200, body.count)]),
                                              prefer: "resolution=ignore-duplicates,return=minimal", timeout: 30)
                }
            } catch {
                return SaveFailure.message(for: error)
            }
            if let j = books.firstIndex(where: { $0.id == targetId }) {
                let have = Set(books[j].stickerIds)
                books[j].entries += rows.filter { !have.contains($0.stickerId) }
                books[j].updatedAt = Date()
            }
            _ = try? await client.rest("PATCH", "books?id=eq.\(targetId)", body: ["updated_at": ISO8601DateFormatter().string(from: Date())],
                                       prefer: "return=minimal")
        }
        if whole {
            // The book's pages go with its words before the book is deleted (deleting it removes its pages).
            PageStore.shared.moveBook(sourceId, to: targetId)
            return await delete(sourceId)
        }
        guard let i = books.firstIndex(where: { $0.id == sourceId }) else { return nil }
        let before = books[i]
        books[i].entries.removeAll { wanted.contains($0.stickerId) }
        do {
            // Not `remove`: the words' places on their page stay (the page still shows them, now for the other book).
            _ = try await NativeAPI.call("removeBookWords", ["book_id": sourceId, "sticker_ids": Array(wanted)], timeout: 30)
            return nil
        } catch {
            if let j = books.firstIndex(where: { $0.id == sourceId }) { books[j] = before }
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

    /// Keeps the words' printed numbers and their parts (`book_entries.number` / `section`, owner 2026-12-01: 番号順に
    /// 並べて). Shown at once; a number the server did not take is read again next time (the order falls back to the
    /// order added). `items`: sticker → (number, part).
    func setNumbers(_ id: String, _ items: [String: (number: Int, section: String?)]) async {
        guard !items.isEmpty else { return }
        if let i = books.firstIndex(where: { $0.id == id }) {
            for j in books[i].entries.indices {
                guard let n = items[books[i].entries[j].stickerId] else { continue }
                books[i].entries[j].number = n.number
                books[i].entries[j].section = n.section
            }
        }
        await Self.saveNumbers(id, items)
    }

    /// Writes the numbers to the book's rows (owner-only rows, `book_entries`).
    static func saveNumbers(_ id: String, _ items: [String: (number: Int, section: String?)]) async {
        for (sticker, n) in items {
            let body: [String: Any] = ["number": n.number, "section": n.section ?? NSNull()]
            _ = try? await SupabaseClient.shared.rest("PATCH", "book_entries?book_id=eq.\(id)&sticker_id=eq.\(sticker)",
                                                      body: body, prefer: "return=minimal")
        }
    }

    /// The book's numbered words as the server keeps them (the parts a new page goes on with, the lessons they hold).
    static func numberedEntries(_ id: String) async -> [Book.Entry] {
        struct Row: Decodable {
            let sticker_id: String
            let position: Int
            let number: Int?
            let section: String?
        }
        guard let data = try? await SupabaseClient.shared.rest(
            "GET", "book_entries?book_id=eq.\(id)&number=not.is.null&select=sticker_id,position,number,section"
        ), let rows = try? JSONDecoder().decode([Row].self, from: data) else { return [] }
        return rows.map { Book.Entry(stickerId: $0.sticker_id, cropPath: nil, position: $0.position, number: $0.number, section: $0.section) }
    }

    /// The part the book's numbered words have reached (the last one added): a page with no heading goes on with it.
    static func lastSection(_ id: String) async -> String? {
        struct Row: Decodable { let section: String? }
        guard let data = try? await SupabaseClient.shared.rest(
            "GET", "book_entries?book_id=eq.\(id)&number=not.is.null&select=section&order=position.desc&limit=1"
        ), let rows = try? JSONDecoder().decode([Row].self, from: data) else { return nil }
        return rows.first?.section
    }

    /// Words added before the numbers were kept: their numbers read again from the pages photographed on this phone
    /// (`BookOrder.numbers`). Pages without a part's heading take the part the book's numbered words had reached.
    /// Once per book per launch.
    func backfillNumbers(_ id: String) async {
        guard !isPreview, !backfilled.contains(id), let book = book(id) else { return }
        backfilled.insert(id)
        let missing = Set(book.entries.filter { $0.number == nil }.map(\.stickerId))
        guard !missing.isEmpty else { return }
        var found: [String: (number: Int, section: String?)] = [:]
        var current = BookOrder.lastSection(book.entries)
        for stored in PageStore.shared.pages(in: id) {
            let words = stored.words.filter { missing.contains($0.stickerId) && found[$0.stickerId] == nil }
            guard !words.isEmpty, let image = await PageStore.shared.image(stored) else { continue }
            let page = await PageReader.read(image)
            guard let got = BookOrder.numbers(on: page, words: words) else { continue }
            // The words in reading order (left column first, top to bottom): a word under no heading on this page
            // goes on with the part before it.
            let order = words.compactMap { w -> (String, CGRect)? in
                guard got[w.stickerId] != nil, let b = w.boxes.first else { return nil }
                return (w.stickerId, b)
            }.sorted { ($0.1.minX > 0.5 ? 1 : 0, $0.1.minY) < ($1.1.minX > 0.5 ? 1 : 0, $1.1.minY) }
            for (sticker, _) in order {
                guard var n = got[sticker] else { continue }
                if n.section == nil {
                    n.section = current
                } else {
                    // The page's part under the lesson the book had reached (a heading names the part, not the lesson).
                    n.section = BookOrder.joined(lesson: BookOrder.split(current).lesson, part: n.section)
                    current = n.section
                }
                found[sticker] = n
            }
        }
        // Words still under no part: the part that does not have their number yet (a part counts each number once).
        var parts: [String: Set<Int>] = [:]
        for e in book.entries where e.number != nil && e.section != nil { parts[e.section!, default: []].insert(e.number!) }
        for n in found.values where n.section != nil { parts[n.section!, default: []].insert(n.number) }
        for (sticker, n) in found where n.section == nil {
            guard let part = BookOrder.likelyPart(for: n.number, among: parts) else { continue }
            found[sticker] = (n.number, part)
            parts[part, default: []].insert(n.number)
        }
        await setNumbers(id, found)
    }
    @ObservationIgnored private var backfilled: Set<String> = []

    /// A book whose lessons were mixed (owner 2026-12-06: 5-1's 第四課 and 第五課 under one 引言 and one 課文一): each
    /// numbered word gets its lesson (`BookOrder.lessons`) — told by the running heads of the pages photographed on this
    /// phone, and by where a part's numbers start again. Once per book per launch.
    func backfillLessons(_ id: String) async {
        guard !isPreview, !lessonsChecked.contains(id), let book = book(id) else { return }
        lessonsChecked.insert(id)
        let numbered = book.entries.filter { $0.number != nil }
        guard numbered.contains(where: { BookOrder.split($0.section).lesson == nil }) else { return }
        // Only a book that holds more than one lesson, or names some: the pages' running heads are read only then.
        let keys = numbered.map { "\(BookOrder.split($0.section).part ?? "")#\($0.number ?? 0)" }
        let repeats = Set(keys).count < keys.count
        let named = numbered.contains { BookOrder.split($0.section).lesson != nil }
        guard repeats || named else { return }
        var known: [String: String] = [:]
        for stored in PageStore.shared.pages(in: id) {
            guard stored.words.contains(where: { s in numbered.contains { $0.stickerId == s.stickerId } }),
                  let image = await PageStore.shared.image(stored) else { continue }
            let page = await PageReader.read(image)
            guard let lesson = BookOrder.runningHeadLesson(page) else { continue }
            for w in stored.words { known[w.stickerId] = lesson }
        }
        let changed = BookOrder.lessons(of: book.entries, known: known)
        guard !changed.isEmpty else { return }
        var items: [String: (number: Int, section: String?)] = [:]
        for e in numbered { if let s = changed[e.stickerId], let n = e.number { items[e.stickerId] = (n, s) } }
        await setNumbers(id, items)
    }
    @ObservationIgnored private var lessonsChecked: Set<String> = []

    /// A word deleted from its own page: out of every book on this phone (the server's rows went with the sticker).
    func forget(stickerId: String) {
        for i in books.indices { books[i].entries.removeAll { $0.stickerId == stickerId } }
    }

    func reset() {
        backfilled = []
        lessonsChecked = []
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
