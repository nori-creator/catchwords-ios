import SwiftUI

/// The 単語 step's 小テスト: ten questions on the lesson's words, every one a chunk — chosen for its meaning with the
/// formula in view and said, said from its meaning, or told apart from a similar word in a sentence (`CourseQuiz`;
/// owner 2026-12-10: 「outputで使えるような型で覚えたい。公式で覚えたい」). The screen is the chunk review's
/// (`ReviewDeepView`, light, the word's picture above and the answers at the bottom), heard through the pronunciation
/// work's pass line. 80% passes the step and opens the next one (`CourseStore.record`).
struct CourseWordQuizView: View {
    let place: CoursePlace
    let book: Book
    @Environment(BookStore.self) private var books
    @Environment(DexStore.self) private var dex
    @State private var store = CourseStore.shared
    @State private var model: StudyReviewModel?
    /// The round recorded (once per finish: a retake starts a new round).
    @State private var recorded = false
    #if DEBUG
    /// CI's pictures (`-uiPreview study-wquiz…`): these questions instead of the wordbook's, this one on screen, or the
    /// end with these ones wrong.
    var previewQuestions: [ReviewQuestion]? = nil
    var previewIndex = 0
    var previewWrong: Set<Int>? = nil
    #endif

    var body: some View {
        ZStack {
            AppBackground()
            if let model {
                ReviewDeepView(model: model)
                    .onChange(of: model.phase) { _, phase in finished(phase, model) }
            }
        }
        .onAppear { if model == nil { model = make() } }
    }

    private func make() -> StudyReviewModel {
        #if DEBUG
        if let questions = previewQuestions {
            return .preview(questions, fast: false, index: previewIndex, test: true, wrong: previewWrong, store: books,
                            dex: dex)
        }
        #endif
        return StudyReviewModel(title: book.title, books: [book], store: books, dex: dex, minutes: 0, dailyLimit: 0,
                                fast: false, test: true)
    }

    private func finished(_ phase: StudyReviewModel.Phase, _ model: StudyReviewModel) {
        guard phase == .finished else {
            if phase == .loading { recorded = false }
            return
        }
        guard !recorded, !model.isPreview else { return }
        recorded = true
        let score = model.score
        if score >= CourseProgress.passMark {
            SoundService.shared.play(.c6NewBadge, volume: 0.7)
            Haptics.success()
        }
        Task {
            await store.record(.words, at: place, score: score,
                               detail: ["forms": model.results.map { $0.question.form.rawValue },
                                        "right": model.results.map { $0.correct }])
        }
    }
}
