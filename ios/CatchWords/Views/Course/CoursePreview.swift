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
    struct PreviewWord {
        let word: String
        let pinyin: String
        let zhuyin: String
        let gloss: String
    }

    static let words: [PreviewWord] = [
        ("咖啡", "kāfēi", "ㄎㄚ ㄈㄟ", "コーヒー"), ("喜歡", "xǐhuān", "ㄒㄧˇ ㄏㄨㄢ", "好き"), ("朋友", "péngyǒu", "ㄆㄥˊ ㄧㄡˇ", "友だち"),
        ("今天", "jīntiān", "ㄐㄧㄣ ㄊㄧㄢ", "今日"), ("天氣", "tiānqì", "ㄊㄧㄢ ㄑㄧˋ", "天気"), ("電影", "diànyǐng", "ㄉㄧㄢˋ ㄧㄥˇ", "映画"),
        ("週末", "zhōumò", "ㄓㄡ ㄇㄛˋ", "週末"), ("公園", "gōngyuán", "ㄍㄨㄥ ㄩㄢˊ", "公園"), ("好吃", "hǎochī", "ㄏㄠˇ ㄔ", "おいしい"),
        ("下雨", "xiàyǔ", "ㄒㄧㄚˋ ㄩˇ", "雨が降る"), ("晚上", "wǎnshàng", "ㄨㄢˇ ㄕㄤˋ", "夜"), ("學校", "xuéxiào", "ㄒㄩㄝˊ ㄒㄧㄠˋ", "学校"),
        ("飯店", "fàndiàn", "ㄈㄢˋ ㄉㄧㄢˋ", "ホテル"), ("茶", "chá", "ㄔㄚˊ", "お茶"),
    ].map { PreviewWord(word: $0.0, pinyin: $0.1, zhuyin: $0.2, gloss: $0.3) }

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

/// The words step's quiz on one of its questions — a chunk chosen and said (`study-wquiz`), a chunk said from its meaning
/// (`-say`), two similar words told apart (`-contrast`) — or its end (`-done`). The questions are made up here (everyday
/// chunks, not a lesson's).
struct CourseWordQuizPreview: View {
    var index = 0
    var done = false
    @Environment(BookStore.self) private var books
    @Environment(DexStore.self) private var dex
    @State private var ready = false

    var body: some View {
        ZStack {
            AppBackground()
            if ready, let book = books.books.first {
                CourseWordQuizView(place: CoursePreviewData.place(2), book: book,
                                   previewQuestions: CoursePreviewData.quizQuestions(), previewIndex: index,
                                   previewWrong: done ? [3] : nil)
            }
        }
        .onAppear {
            CoursePreviewData.install(books: books, dex: dex)
            ready = true
        }
    }
}

extension CoursePreviewData {
    /// Ten made-up chunk questions on everyday words (the first three are the ones pictured: 選んで言う, チャンクを言う,
    /// 使い分け).
    static func quizQuestions() -> [ReviewQuestion] {
        func q(_ i: Int, _ head: String, _ form: ReviewForm, chunk: String, formula: [GrammarPart], ask: String,
               options: [(String, Bool)] = [], expected: String? = nil, before: String = "", after: String = "",
               note: String = "") -> ReviewQuestion {
            var x = ReviewQuestion(
                id: "preview-quiz-\(i)", stickerId: "preview-word-\(i)", headword: head, stage: CourseQuiz.stage, form: form,
                chunk: chunk, formula: formula, keys: formula.filter { $0.kind == .key }.map(\.text), marks: [head],
                ask: ask, showsFormula: form != .contrast,
                options: options.map { ReviewQuestion.Option(text: $0.0, right: $0.1, why: "") },
                expected: expected ?? chunk, before: before, after: after, question: nil, strength: 0.6)
            x.note = note
            return x
        }
        let key = GrammarPart.Kind.key, slot = GrammarPart.Kind.slot, word = GrammarPart.Kind.word
        return [
            q(0, "喜歡", .chooseSay, chunk: "喜歡看電影", formula: [.init(text: "喜歡", kind: key), .init(text: "動作", kind: slot)],
              ask: "映画を見るのが好き",
              options: [("喜歡看電視", false), ("喜歡看電影", true), ("喜歡拍電影", false), ("喜歡看書", false)]),
            q(1, "週末", .sayChunk, chunk: "這個週末", formula: [.init(text: "這個", kind: word), .init(text: "週末", kind: key)],
              ask: "この週末"),
            q(2, "好喝", .contrast, chunk: "很好喝", formula: [.init(text: "很", kind: word), .init(text: "好喝", kind: key)],
              ask: "このコーヒーはとてもおいしい。", options: [("好吃", false), ("好喝", true)], expected: "這杯咖啡很好喝。",
              before: "這杯咖啡很", after: "。", note: "飲み物は「好喝」、食べ物は「好吃」。"),
            q(3, "朋友", .chooseSay, chunk: "跟朋友去", formula: [.init(text: "跟", kind: word), .init(text: "人", kind: slot),
                                                               .init(text: "去", kind: word)],
              ask: "友だちと行く", options: [("跟朋友去", true), ("跟家人去", false), ("跟朋友來", false), ("找朋友去", false)]),
            q(4, "天氣", .sayChunk, chunk: "天氣很好", formula: [.init(text: "天氣", kind: key), .init(text: "很", kind: word),
                                                             .init(text: "様子", kind: slot)], ask: "天気がいい"),
            q(5, "公園", .chooseSay, chunk: "去公園散步", formula: [.init(text: "去", kind: word), .init(text: "公園", kind: key),
                                                              .init(text: "動作", kind: slot)],
              ask: "公園へ散歩に行く", options: [("去公園散步", true), ("在公園散步", false), ("去公園跑步", false), ("去學校散步", false)]),
            q(6, "晚上", .sayChunk, chunk: "今天晚上", formula: [.init(text: "今天", kind: word), .init(text: "晚上", kind: key)],
              ask: "今夜"),
            q(7, "電影", .chooseSay, chunk: "看電影", formula: [.init(text: "看", kind: word), .init(text: "電影", kind: key)],
              ask: "映画を見る", options: [("看電影", true), ("看電視", false), ("拍電影", false), ("聽音樂", false)]),
            q(8, "學校", .sayChunk, chunk: "去學校", formula: [.init(text: "去", kind: word), .init(text: "學校", kind: key)],
              ask: "学校へ行く"),
            q(9, "茶", .chooseSay, chunk: "喝茶", formula: [.init(text: "喝", kind: word), .init(text: "茶", kind: key)],
              ask: "お茶を飲む", options: [("喝茶", true), ("喝水", false), ("泡茶", false), ("買茶", false)]),
        ]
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
