#if DEBUG
import SwiftUI

/// The developer's 学習 for CI's pictures (`-uiPreview study…`, .github/workflows/ios-study-preview.yml): the tab's page
/// with the course, the wordbooks, grammar and 発音, a lesson, the grammar step and both quizzes — the developer's view
/// without a sign-in, the server or a microphone.
///
/// The lessons, their titles and words are made up here for the pictures (owner 2026-12-09: the textbook's own lists,
/// texts and explanations never go into the repository); the grammar pages are the app's own (`grammar-ja.json`).
enum CoursePreviewData {
    static func place(_ lesson: Int) -> CoursePlace { CoursePlace(level: 1, part: 1, lesson: lesson) }

    /// Five made-up lessons: the first two with words and written grammar pages, the rest waiting.
    static func items() -> [CourseItem] {
        let lessons: [(String, String)] = [
            ("早安", "あいさつする"), ("在咖啡店", "注文する"), ("我的朋友", "人を紹介する"),
            ("週末去哪裡", "予定を話す"), ("下雨了", "天気を話す"),
        ]
        let points = GrammarBook.points(lang: "ja")
        var out: [CourseItem] = []
        for (i, (title, topic)) in lessons.enumerated() {
            let n = i + 1
            let p = place(n)
            out.append(CourseItem(id: "preview-lesson-\(n)", place: p, kind: "lesson", key: "L\(n)",
                                  source: CourseSource(title: title, topic: topic)))
            let words = Array(Self.words.dropFirst(i * 2).prefix(8)).enumerated().map { j, w in
                CourseWord(no: j + 1, word: w.word, pinyin: w.pinyin, gloss: w.gloss, group: j < 5 ? "生詞一" : "生詞二")
            }
            out.append(CourseItem(id: "preview-words-\(n)", place: p, kind: "words", key: "L\(n)", status: n <= 2 ? "ready" : "pending",
                                  source: CourseSource(words: words),
                                  book: n <= 2 ? CourseBookRef(bookId: "preview-book-0", stickerIds: []) : nil))
            for k in 0..<2 {
                let point = n <= 2 && points.indices.contains((n - 1) * 2 + k) ? points[(n - 1) * 2 + k] : nil
                out.append(CourseItem(id: "preview-grammar-\(n)-\(k)", place: p, kind: "grammar", key: "L\(n)-\(k + 1)",
                                      position: k, status: point == nil ? "pending" : "ready",
                                      source: CourseSource(pattern: point?.pattern ?? "A 是 B", about: point?.gist),
                                      point: point))
            }
            out.append(CourseItem(id: "preview-passage-\(n)", place: p, kind: "passage", key: "L\(n)-1", status: "pending",
                                  source: CourseSource(lines: [])))
        }
        return out
    }

    /// Lesson 1 passed (words and grammar), lesson 2's words passed: つづきから is lesson 2's grammar.
    static func attempts() -> [CourseAttempt] {
        [
            CourseAttempt(level: 1, part: 1, lesson: 1, step: CourseStep.words.rawValue, score: 90, passed: true, createdAt: Date()),
            CourseAttempt(level: 1, part: 1, lesson: 1, step: CourseStep.grammar.rawValue, score: 85, passed: true, createdAt: Date()),
            CourseAttempt(level: 1, part: 1, lesson: 2, step: CourseStep.words.rawValue, score: 100, passed: true, createdAt: Date()),
        ]
    }

    /// Everyday words (a made-up list, not a lesson's): characters, pinyin, zhuyin, meaning.
    static let words: [CourseQuiz.Word] = [
        ("咖啡", "kāfēi", "ㄎㄚ ㄈㄟ", "コーヒー"), ("喜歡", "xǐhuān", "ㄒㄧˇ ㄏㄨㄢ", "好き"), ("朋友", "péngyǒu", "ㄆㄥˊ ㄧㄡˇ", "友だち"),
        ("今天", "jīntiān", "ㄐㄧㄣ ㄊㄧㄢ", "今日"), ("天氣", "tiānqì", "ㄊㄧㄢ ㄑㄧˋ", "天気"), ("電影", "diànyǐng", "ㄉㄧㄢˋ ㄧㄥˇ", "映画"),
        ("週末", "zhōumò", "ㄓㄡ ㄇㄛˋ", "週末"), ("公園", "gōngyuán", "ㄍㄨㄥ ㄩㄢˊ", "公園"), ("好吃", "hǎochī", "ㄏㄠˇ ㄔ", "おいしい"),
        ("下雨", "xiàyǔ", "ㄒㄧㄚˋ ㄩˇ", "雨が降る"), ("晚上", "wǎnshàng", "ㄨㄢˇ ㄕㄤˋ", "夜"), ("學校", "xuéxiào", "ㄒㄩㄝˊ ㄒㄧㄠˋ", "学校"),
        ("飯店", "fàndiàn", "ㄈㄢˋ ㄉㄧㄢˋ", "ホテル"), ("茶", "chá", "ㄔㄚˊ", "お茶"),
    ].enumerated().map { i, w in CourseQuiz.Word(id: "preview-word-\(i)", word: w.0, pinyin: w.1, zhuyin: w.2, gloss: w.3) }

    @MainActor static func install(books: BookStore, dex: DexStore) {
        AdminAccess.shared.preview()
        CourseStore.shared.preview(items: items(), attempts: attempts())
        books.preview(BooksPreviewData.books())
        for (k, v) in BooksPreviewData.reviews() { dex.reviews[k] = v }
    }
}

/// The 学習 tab as it opens (`study`), or scrolled to one of its parts (`study-books`, `study-grammar`, `study-pron`), over
/// the real tab bar with 学習 chosen.
struct StudyTabPreview: View {
    var startAt: String? = nil
    @Environment(BookStore.self) private var books
    @Environment(DexStore.self) private var dex
    @Environment(AppRouter.self) private var router
    @State private var tab: AppTab = .review
    @State private var ready = false

    var body: some View {
        ZStack(alignment: .bottom) {
            if ready {
                StudyHomeView(startAt: startAt)
            }
            CapsuleTabBar(selection: $tab, onCamera: false)
                .frame(height: 90)
                .padding(.bottom, 4)
        }
        .onAppear {
            CoursePreviewData.install(books: books, dex: dex)
            router.tab = .review
            router.reviewStudy = true
            ready = true
        }
    }
}

/// A lesson's page (`study-lesson`: lesson 2, its words passed, its grammar next).
struct CourseLessonPreview: View {
    @Environment(BookStore.self) private var books
    @Environment(DexStore.self) private var dex
    @State private var ready = false

    var body: some View {
        // A ground under the screen: an empty Group never appears, so its onAppear never ran.
        ZStack {
            AppBackground()
            if ready { CourseLessonView(place: CoursePreviewData.place(2)) }
        }
        .onAppear {
            CoursePreviewData.install(books: books, dex: dex)
            ready = true
        }
    }
}

/// The grammar step (`study-grammarstep`): lesson 2's pages, written, and the quiz under them.
struct CourseGrammarStepPreview: View {
    @Environment(BookStore.self) private var books
    @Environment(DexStore.self) private var dex
    @State private var ready = false

    var body: some View {
        NavigationStack {
            if ready { CourseGrammarStepView(place: CoursePreviewData.place(2)) }
        }
        .onAppear {
            CoursePreviewData.install(books: books, dex: dex)
            ready = true
        }
    }
}

/// The words step's quiz on a question of one kind, or its result (`study-wquiz`, `-meaning`, `-say`, `-done`).
struct CourseWordQuizPreview: View {
    var kind: CourseQuiz.Kind? = .listen
    var done = false
    @Environment(BookStore.self) private var books
    @Environment(DexStore.self) private var dex
    @State private var ready = false

    var body: some View {
        ZStack {
            AppBackground()
            if ready, let book = books.books.first {
                CourseWordQuizView(place: CoursePreviewData.place(2), book: book,
                                   previewWords: Array(CoursePreviewData.words.prefix(10)), previewKind: kind, previewDone: done)
            }
        }
        .onAppear {
            CoursePreviewData.install(books: books, dex: dex)
            ready = true
        }
    }
}

/// The grammar step's quiz on a question of one kind, or its result (`study-gquiz`, `-order`, `-say`, `-done`).
struct CourseGrammarQuizPreview: View {
    var kind: CourseGrammarQuiz.Kind? = .pick
    var done = false
    @Environment(BookStore.self) private var books
    @Environment(DexStore.self) private var dex
    @State private var ready = false

    var body: some View {
        ZStack {
            AppBackground()
            if ready {
                CourseGrammarQuizView(place: CoursePreviewData.place(2), points: GrammarBook.points(lang: "ja"),
                                      previewKind: kind, previewDone: done)
            }
        }
        .onAppear {
            CoursePreviewData.install(books: books, dex: dex)
            ready = true
        }
    }
}

/// The 図鑑 tab and 設定 as the developer sees them now (`study-dex`, `study-settings`): no 単語帳 side, no pronunciation
/// under 開発者.
struct StudyDeveloperPreview: View {
    var settings = false
    @Environment(BookStore.self) private var books
    @Environment(DexStore.self) private var dex
    @State private var tab: AppTab = .dex
    @State private var ready = false

    var body: some View {
        ZStack(alignment: .bottom) {
            if ready {
                if settings { SettingsView() } else { DexView() }
            }
            CapsuleTabBar(selection: $tab, onCamera: false)
                .frame(height: 90)
                .padding(.bottom, 4)
        }
        .onAppear {
            CoursePreviewData.install(books: books, dex: dex)
            tab = settings ? .settings : .dex
            ready = true
        }
    }
}
#endif
