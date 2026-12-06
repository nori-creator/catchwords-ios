import UIKit

/// One word read from a page (`readPageWords`, one line of the server's stream).
nonisolated struct PageWord: Identifiable, Equatable, Sendable {
    let headword: String
    let pinyin: String
    let zhuyin: String
    /// In the reader's language (the display language).
    let meaning: String
    /// A proper noun (a person's, a place's, a shop's name): not ticked at first (owner 2026-11-28).
    let isName: Bool
    /// Where it is in the page's text (UTF-16 units, `PageText.boxes`). A numbered headword is moved to where its
    /// number is printed (`PageText.numberedPlace`).
    var at: Int
    /// Its number in a textbook's vocabulary list (「01」, as printed), nil for a word of running text.
    var number: String? = nil
    /// Read because the learner pressed it on the photo (ticked, shown first among those it joined).
    var tapped = false

    var id: String { headword }
    var length: Int { headword.utf16.count }
}

/// What the stream says, line by line.
nonisolated enum PageWordEvent: Sendable {
    case word(PageWord)
    /// The page's lesson title, as the AI read it (OCR's slips mended): the wordbook's name.
    case title(String)
    /// The read is over: `next` is where 「続きを読む」 starts (nil: the page is done), `left` the free words left today
    /// (nil: no limit), `list` the page was a numbered vocabulary list (its examples' words are read on their own).
    case done(next: Int?, count: Int, left: Int?, list: Bool)
    case failed(String)

    static func decode(_ line: Data) -> PageWordEvent? {
        guard let o = try? JSONSerialization.jsonObject(with: line) as? [String: Any], let t = o["t"] as? String else { return nil }
        switch t {
        case "word":
            guard let w = o["w"] as? String, !w.isEmpty else { return nil }
            let no = (o["no"] as? String).flatMap { $0.isEmpty ? nil : $0 }
            return .word(PageWord(headword: w, pinyin: o["p"] as? String ?? "", zhuyin: o["z"] as? String ?? "",
                                  meaning: o["m"] as? String ?? "", isName: (o["k"] as? String) == "name",
                                  at: (o["at"] as? Int) ?? -1, number: no))
        case "title":
            guard let title = o["title"] as? String, !title.isEmpty else { return nil }
            return .title(title)
        case "done":
            return .done(next: o["next"] as? Int, count: (o["n"] as? Int) ?? 0, left: o["left"] as? Int,
                         list: (o["list"] as? Bool) ?? false)
        case "error":
            return .failed(o["message"] as? String ?? "")
        default:
            return nil
        }
    }
}

/// A wordbook as the save's destination list shows it (`listBooks`).
nonisolated struct BookSummary: Identifiable, Equatable, Sendable, Decodable {
    let id: String
    let title: String
    let count: Int
}

extension NativeAPI {
    /// A function that answers line by line (`NATIVE_STREAM_FNS` on the server: one JSON object per line). The same
    /// consent gate, sign-in and errors as `call`; each line arrives as soon as the server sends it.
    static func streamLines(_ fn: String, _ data: [String: Any], timeout: TimeInterval = 60) -> AsyncThrowingStream<Data, Error> {
        let payload = try? JSONSerialization.data(withJSONObject: ["fn": fn, "data": data])
        let gated = AIConsent.aiFunctions.contains(fn) && !AIConsent.shared.allowsSending()
        let consentVersion = String(AIConsent.currentVersion)
        return AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    if gated { throw APIError.aiConsentRequired }
                    guard let payload else { throw APIError.decoding }
                    let client = SupabaseClient.shared
                    try await client.refreshForRequest()
                    guard let token = client.session?.accessToken else { throw APIError.unauthorized }
                    var req = URLRequest(url: AppConfig.nativeFunctionURL, timeoutInterval: timeout)
                    req.httpMethod = "POST"
                    req.setValue("application/json", forHTTPHeaderField: "Content-Type")
                    req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
                    req.setValue(consentVersion, forHTTPHeaderField: "AI-Consent-Version")
                    req.httpBody = payload
                    let bytes: URLSession.AsyncBytes
                    let response: URLResponse
                    do {
                        (bytes, response) = try await URLSession.shared.bytes(for: req)
                    } catch let e as URLError {
                        throw APIError.from(e)
                    }
                    guard let http = response as? HTTPURLResponse else { throw APIError.decoding }
                    if http.statusCode != 200 {
                        var body = Data()
                        for try await b in bytes {
                            body.append(b)
                            if body.count > 8192 { break }
                        }
                        let json = try? JSONSerialization.jsonObject(with: body) as? [String: Any]
                        let message = (json?["error"] as? String) ?? ""
                        switch http.statusCode {
                        case 401: throw APIError.unauthorized
                        case 403 where message.hasPrefix("AI_CONSENT_REQUIRED"): throw APIError.aiConsentRequired
                        case 429: throw APIError.limit(message.isEmpty ? APIError.dailyCapMessage : message)
                        default: throw APIError.server(http.statusCode, message)
                        }
                    }
                    for try await line in bytes.lines {
                        if Task.isCancelled { break }
                        if !line.isEmpty { continuation.yield(Data(line.utf8)) }
                    }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }
}

/// The text-scan wordbook's calls (`server/src/lib/page-words.functions.ts`).
enum PageWordsAPI {
    /// The page's words, one by one, from `from` (0, or the last read's `next`).
    /// The longest page the server takes (`PAGE_TEXT_MAX`, UTF-16 units — what `at` counts in).
    static let textLimit = 20_000

    /// `skip`: the words already in the list for this page (an earlier read, or 「もう一度」) — the server leaves them out
    /// and does not count them against the 30 a read or the free day's 60.
    ///
    /// `examples`: a vocabulary list's example sentences (its numbered headwords were read first). `tap`: the word the
    /// learner pressed on the photo — the unit pressed and its line (one word, nothing after it). The developer reads a
    /// whole page at once (owner 2026-11-30: 「開発者の私だけ制限なくして」; the server checks the role).
    static func read(text: String, from: Int, skip: [String] = [], examples: Bool = false,
                     tap: (at: Int, line: Range<Int>)? = nil) -> AsyncThrowingStream<PageWordEvent, Error> {
        var body: [String: Any] = [
            "text": limited(text), "from": from, "max": AdminAccess.shared.isAdmin ? 300 : 30,
            "skip": Array(skip.prefix(300)), "targetLanguage": NativeAPI.targetLanguage,
            "pass": examples ? "examples" : "auto",
        ]
        if let tap { body["tap"] = ["at": tap.at, "start": tap.line.lowerBound, "end": tap.line.upperBound] }
        let lines = NativeAPI.streamLines("readPageWords", body, timeout: AdminAccess.shared.isAdmin ? 120 : 60)
        return AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    for try await line in lines {
                        if let ev = PageWordEvent.decode(line) { continuation.yield(ev) }
                    }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    /// The page's text cut to `textLimit` UTF-16 units without splitting a character (a longer page reads its first part).
    static func limited(_ text: String) -> String {
        guard text.utf16.count > textLimit else { return text }
        var out = ""
        var units = 0
        for ch in text {
            let n = String(ch).utf16.count
            if units + n > textLimit { break }
            out.append(ch)
            units += n
        }
        return out
    }

    /// How many words one `addBookWords` takes (the server's `PAGE_READ_MAX`); more go in several calls into one book.
    static let addBatch = 30

    struct Added: Decodable {
        struct Book: Decodable { let id: String; let title: String }
        struct Entry: Decodable {
            let stickerId: String
            let wordId: String?
            let headword: String
            enum CodingKeys: String, CodingKey { case stickerId = "sticker_id", wordId = "word_id", headword }
        }
        let book: Book
        let entries: [Entry]
    }

    /// Puts the chosen words into a wordbook (a new one named `title`, or `bookId`). `crops`: each word's picture,
    /// uploaded first (the characters cut from the page; the page itself is never uploaded).
    ///
    /// `bookId` is always given (a new book's id is made by the caller and kept for retries): the server makes the book
    /// with that id if it is not there, so sending again after a time-out never makes a second book. More than 30 words
    /// go 30 at a time into the same book.
    static func add(words: [PageWord], crops: [String: UIImage], bookId: String, title: String) async throws -> Added {
        guard let uid = SupabaseClient.shared.userId else { throw APIError.unauthorized }
        let stamp = Int(Date().timeIntervalSince1970 * 1000)
        var paths: [String: String] = [:]
        await withTaskGroup(of: (String, String?).self) { group in
            for (i, w) in words.enumerated() {
                guard let crop = crops[w.headword], let jpeg = crop.jpegData(compressionQuality: 0.85) else { continue }
                let path = "\(uid)/\(stamp)-crop\(i).jpg"
                group.addTask {
                    let ok = (try? await SupabaseClient.shared.upload(jpeg, path: path)) != nil
                    return (w.headword, ok ? path : nil)
                }
            }
            for await (headword, path) in group { if let path { paths[headword] = path } }
        }
        let book: [String: Any] = ["title": title, "id": bookId]
        let list: [[String: Any]] = words.map { w in
            var row: [String: Any] = [
                "headword": w.headword, "pinyin": w.pinyin, "reading_zhuyin": w.zhuyin,
                "meaning": w.meaning.isEmpty ? w.headword : w.meaning,
            ]
            if let p = paths[w.headword] { row["crop_path"] = p }
            return row
        }
        var made: Added.Book?
        var entries: [Added.Entry] = []
        for start in stride(from: 0, to: list.count, by: addBatch) {
            let part = Array(list[start..<min(start + addBatch, list.count)])
            let got = try await NativeAPI.call("addBookWords", [
                "book": book, "targetLanguage": NativeAPI.targetLanguage, "words": part,
            ], as: Added.self, timeout: 90, asUser: uid)
            made = made ?? got.book
            entries += got.entries
        }
        guard let made else { throw APIError.server(0, "") }
        return Added(book: made, entries: entries)
    }

    static func books() async -> [BookSummary] {
        (try? await NativeAPI.call("listBooks", [:], as: [BookSummary].self, timeout: 20)) ?? []
    }

    /// The characters of one word cut from the page, a little wider than its box (the word's picture). A word broken
    /// over two lines is cut on its first line.
    static func crop(_ photo: UIImage, page: PageText, word: PageWord) -> UIImage? {
        guard let box = page.lineBoxes(at: word.at, length: word.length).first, let cg = photo.cgImage else { return nil }
        let w = CGFloat(cg.width), h = CGFloat(cg.height)
        let padX = box.height * 0.25, padY = box.height * 0.3
        let rect = CGRect(x: (box.minX - padX) * w, y: (box.minY - padY) * h,
                          width: (box.width + padX * 2) * w, height: (box.height + padY * 2) * h)
            .intersection(CGRect(x: 0, y: 0, width: w, height: h)).integral
        guard rect.width > 4, rect.height > 4, let cut = cg.cropping(to: rect) else { return nil }
        return UIImage(cgImage: cut)
    }
}
