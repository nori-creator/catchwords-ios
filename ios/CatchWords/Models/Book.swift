import Foundation

/// A wordbook (文字で撮る単語帳, owner 2026-11-28〜29): one per photographed page by default, named after the page's
/// heading. Its words are stickers (`capture_type` 'scan', or a dex word the page had), kept in `entries` in the order
/// they were added. Read straight from `books` / `book_entries` (owner-only rows); changed through `updateBook` etc.
nonisolated struct Book: Identifiable, Equatable, Sendable, Decodable {
    struct Entry: Equatable, Sendable, Decodable {
        let stickerId: String
        /// The word's characters cut from the page it was read on.
        let cropPath: String?
        let position: Int
        /// Its printed number in the textbook's vocabulary list (01 → 1), nil for a word read from running text.
        var number: Int? = nil
        /// The part of the lesson the number counts in (引言, 課文一…: each counts from 01 again). `BookOrder`.
        var section: String? = nil

        enum CodingKeys: String, CodingKey {
            case stickerId = "sticker_id", cropPath = "crop_path", position, number, section
        }
    }

    let id: String
    var title: String
    /// The learner's own photo for the cover (only they see it), or nil: the cloth cover in `coverColor`.
    var coverPath: String?
    var coverColor: String?
    /// The learner's own photo of the book's spine, straightened (`SpineCrop`), or nil: the cloth spine. Only they see it.
    var spinePath: String?
    /// 聽寫の日 (`YYYY-MM-DD`), when the class has its dictation of this book's words.
    var examDay: String?
    var createdAt: Date?
    var updatedAt: Date?
    var entries: [Entry]

    enum CodingKeys: String, CodingKey {
        case id, title, entries = "book_entries"
        case coverPath = "cover_path", coverColor = "cover_color", spinePath = "spine_path", examDay = "exam_date"
        case createdAt = "created_at", updatedAt = "updated_at"
    }

    init(id: String, title: String, coverPath: String? = nil, coverColor: String? = nil, spinePath: String? = nil,
         examDay: String? = nil, createdAt: Date? = nil, updatedAt: Date? = nil, entries: [Entry] = []) {
        self.id = id
        self.title = title
        self.coverPath = coverPath
        self.coverColor = coverColor
        self.spinePath = spinePath
        self.examDay = examDay
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.entries = entries
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        title = try c.decode(String.self, forKey: .title)
        coverPath = try c.decodeIfPresent(String.self, forKey: .coverPath)
        coverColor = try c.decodeIfPresent(String.self, forKey: .coverColor)
        spinePath = try? c.decodeIfPresent(String.self, forKey: .spinePath)
        examDay = try c.decodeIfPresent(String.self, forKey: .examDay)
        createdAt = try? c.decodeIfPresent(Date.self, forKey: .createdAt)
        updatedAt = try? c.decodeIfPresent(Date.self, forKey: .updatedAt)
        entries = ((try? c.decodeIfPresent([Entry].self, forKey: .entries)) ?? []).sorted { $0.position < $1.position }
    }

    var stickerIds: [String] { entries.map(\.stickerId) }

    /// The words in the textbook's order: by part and printed number, then the words without a number as added.
    var ordered: [Entry] { BookOrder.ordered(entries) }

    /// 聽寫の日 as a day in Taiwan (the class's calendar).
    var examDate: Date? { examDay.flatMap(Self.day(from:)) }

    nonisolated(unsafe) static let dayFormat: DateFormatter = {
        let f = DateFormatter()
        f.calendar = Calendar(identifier: .gregorian)
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "Asia/Taipei")
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()

    static func day(from s: String) -> Date? { dayFormat.date(from: s) }
    static func dayString(_ d: Date) -> String { dayFormat.string(from: d) }
}

/// What the shelf and a book's page show about a book's words, from the reviews this phone has read.
nonisolated struct BookProgress: Equatable, Sendable {
    var words: Int
    /// Words the learner keeps: reviewed into an interval of a week or more and still above 70 % now (a word just added
    /// is at 100 % but not learned yet).
    var learned: Int
    /// Words due now (the review the book's 復習 would give).
    var due: Int

    var learnedShare: Double { words == 0 ? 0 : Double(learned) / Double(words) }
    var learnedPercent: Int { Int((learnedShare * 100).rounded()) }

    static let learnedInterval = 7
    static let learnedMemory = 70
}
