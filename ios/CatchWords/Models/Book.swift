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
    /// The course volume the book is (`books.course_level` / `course_part`: 當代中文課程 5-1 → 5 and 1), when marked.
    var courseLevel: Int?
    var coursePart: Int?

    enum CodingKeys: String, CodingKey {
        case id, title, entries = "book_entries"
        case coverPath = "cover_path", coverColor = "cover_color", spinePath = "spine_path", examDay = "exam_date"
        case createdAt = "created_at", updatedAt = "updated_at"
        case courseLevel = "course_level", coursePart = "course_part"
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
        courseLevel = try? c.decodeIfPresent(Int.self, forKey: .courseLevel)
        coursePart = try? c.decodeIfPresent(Int.self, forKey: .coursePart)
    }

    /// The MTC textbook volume this book is (owner 2026-12-10: 「スキャンした5-1の単語帳はコースに統合して…mtcのものは
    /// コースに統合する」): marked on the book, or named so — 「當代中文課程 5-1」 as the camera titles a page of it.
    /// Such a book's lessons are the course's (学習 › コース), not the shelf's.
    var courseVolume: (level: Int, part: Int)? {
        if let l = courseLevel, let p = coursePart, (1...6).contains(l), (1...3).contains(p) { return (l, p) }
        return Self.volume(in: title)
    }

    /// 「當代中文課程 5-1」「当代中文课程5－2」 → (5, 1). Other titles → nil.
    static func volume(in title: String) -> (level: Int, part: Int)? {
        guard let r = title.range(of: #"[當当]代中文[課课]程\s*([1-6])\s*[-－–—]\s*([1-3])"#, options: .regularExpression)
        else { return nil }
        let digits = title[r].filter(\.isNumber).compactMap { Int(String($0)) }
        guard digits.count >= 2 else { return nil }
        let level = digits[digits.count - 2], part = digits[digits.count - 1]
        guard part <= CoursePlace.parts(of: level) else { return nil }
        return (level, part)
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
