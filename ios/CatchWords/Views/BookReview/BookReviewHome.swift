import SwiftUI

/// The 復習 tab's 単語帳 side (owner 2026-11-28: 復習も「図鑑｜単語帳」, all the wordbooks or one): today's numbers, how
/// the words stand by stage (each stage's colour), the 聽寫 days coming, and the round of 10.
struct BookReviewHome: View {
    @Environment(BookStore.self) private var books
    @Environment(DexStore.self) private var dex
    @Environment(ProfileStore.self) private var profile
    @Environment(AppRouter.self) private var router
    @AppStorage("bookReview.scope") private var scopeId: String = ""
    @State private var quiz: BookQuizModel?
    /// The developer's review: every question a chunk (owner 2026-12-10: 「ただ喜歡が好きって覚えても使えない」).
    @State private var deep: StudyReviewModel?
    @State private var quizTitle = ""
    /// Today's wordbook reviews and new words, from the server's history (every phone of the account agrees).
    @State private var today = BookDay.Counts(done: 0, newStarted: 0)
    /// Opened from 学習 (the developer's tab): 「‹ 学習」 above the title, no 図鑑｜単語帳 switch.
    var onBack: (() -> Void)? = nil

    private var scope: [Book] {
        if let b = books.book(scopeId) { return [b] }
        return books.books
    }

    private var scopeTitle: String { books.book(scopeId)?.title ?? L("すべての単語帳") }

    var body: some View {
        ZStack {
            AppBackground()
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    // The switch at the top right, as on the 図鑑 side of the review (owner 2026-11-30).
                    if let onBack {
                        StudyBackPill(action: onBack)
                    }
                    HStack(alignment: .center, spacing: 10) {
                        Text(L("単語帳の復習"))
                            .scaledFont(size: 26, weight: .heavy)
                            .foregroundStyle(Theme.foreground)
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)
                        Spacer(minLength: 8)
                        if onBack == nil {
                            DexBookSwitch(books: true, tab: .review)
                        }
                    }
                    if !books.hasLoaded {
                        ProgressView().frame(maxWidth: .infinity, minHeight: 200)
                    } else if books.books.isEmpty {
                        emptyCard
                    } else {
                        scopePicker
                        todayCard
                        stageCard
                        examCard
                        startButton
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, 4)
                .padding(.bottom, router.barRoom(120, rail: 32))
            }
            .scrollIndicators(.hidden)
        }
        .task(id: quiz == nil && deep == nil) {
            guard quiz == nil, deep == nil else { return }
            await books.load()
            await dex.loadBookWords(books.books.flatMap(\.stickerIds))
            today = await BookDay.counts(stickerIds: books.books.flatMap(\.stickerIds))
            await WritingLevels.sync()
        }
        .fullScreenCover(item: Binding(get: { quiz.map(QuizBox.init) }, set: { if $0 == nil { quiz = nil } })) { box in
            BookQuizView(model: box.model, title: quizTitle) { quiz = nil }
        }
        .fullScreenCover(item: Binding(get: { deep.map(DeepBox.init) }, set: { if $0 == nil { deep = nil } })) { box in
            ReviewDeepView(model: box.model)
        }
    }

    struct DeepBox: Identifiable {
        let model: StudyReviewModel
        var id: ObjectIdentifier { ObjectIdentifier(model) }
    }

    struct QuizBox: Identifiable {
        let model: BookQuizModel
        var id: ObjectIdentifier { ObjectIdentifier(model) }
    }

    // MARK: Parts

    private var scopePicker: some View {
        Menu {
            Button { scopeId = "" } label: {
                Label(L("すべての単語帳"), systemImage: scopeId.isEmpty ? "checkmark" : "books.vertical")
            }
            Divider()
            ForEach(books.books) { b in
                Button { scopeId = b.id } label: {
                    Label(b.title, systemImage: scopeId == b.id ? "checkmark" : "book.closed")
                }
            }
        } label: {
            HStack(spacing: 8) {
                Image(systemName: scopeId.isEmpty ? "books.vertical.fill" : "book.closed.fill")
                    .foregroundStyle(Theme.primary)
                Text(scopeTitle)
                    .scaledFont(size: 15, weight: .semibold)
                    .foregroundStyle(Theme.foreground)
                    .lineLimit(1)
                Image(systemName: "chevron.up.chevron.down")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Theme.muted)
            }
            .padding(.horizontal, 14)
            .frame(minHeight: 40)
            .glassCard(20)
        }
        .accessibilityIdentifier("bookreview.scope")
    }

    private var words: [BookQuizWord] { BookQuizModel.words(scope, dex: dex) }

    private var todayCard: some View {
        let list = words
        let now = Date()
        let due = list.filter { $0.reviewed && ($0.dueAt ?? .distantPast) <= now }.count
        let unseen = list.filter { !$0.reviewed }.count
        let newLeft = max(0, BookQuizPlan.newToday(minutes: profile.dailyMinutes, unseen: unseen, daysToExam: daysToExam)
            - today.newStarted)
        let done = today.done
        return HStack(spacing: 0) {
            stat("\(due)", L("今日の復習"))
            Divider().frame(height: 36)
            stat("\(min(newLeft, unseen))", L("新しい語"))
            Divider().frame(height: 36)
            stat("\(done)", L("今日できた数"))
        }
        .padding(.vertical, 14)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay { RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(Theme.border, lineWidth: 0.5) }
    }

    private func stat(_ value: String, _ label: String) -> some View {
        VStack(spacing: 2) {
            Text(verbatim: value)
                .font(.system(size: 26, weight: .bold).monospacedDigit())
                .foregroundStyle(Theme.foreground)
            Text(label)
                .scaledFont(size: 12, weight: .semibold)
                .foregroundStyle(Theme.muted)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
        .frame(maxWidth: .infinity)
    }

    /// How many words stand at each stage (the stages' colours), and which are still new.
    private var stageCard: some View {
        let list = words
        let counts: [BookStage: Int] = Dictionary(grouping: list.filter(\.reviewed)) {
            BookStage.of(intervalDays: $0.intervalDays, reviewed: true, memory: nil)
        }.mapValues(\.count)
        let fresh = list.filter { !$0.reviewed }.count
        let total = max(1, list.count)
        return VStack(alignment: .leading, spacing: 10) {
            Text(L("覚え具合"))
                .scaledFont(size: 13, weight: .semibold)
                .foregroundStyle(Theme.muted)
            GeometryReader { g in
                HStack(spacing: 2) {
                    ForEach(BookStage.allCases, id: \.self) { s in
                        if let n = counts[s], n > 0 {
                            Rectangle().fill(s.color).frame(width: max(3, g.size.width * CGFloat(n) / CGFloat(total)))
                        }
                    }
                    if fresh > 0 {
                        Rectangle().fill(Theme.secondary)
                    }
                }
                .clipShape(Capsule())
            }
            .frame(height: 10)
            FlowRow(spacing: 10) {
                ForEach(BookStage.allCases, id: \.self) { s in
                    HStack(spacing: 5) {
                        Circle().fill(s.color).frame(width: 8, height: 8)
                        Text(L("段\(s.rawValue) \(s.name)") + " \(counts[s] ?? 0)")
                            .scaledFont(size: 12, weight: .medium)
                            .foregroundStyle(Theme.foreground)
                    }
                }
                HStack(spacing: 5) {
                    Circle().fill(Theme.secondary).frame(width: 8, height: 8)
                    Text(L("新しい語") + " \(fresh)")
                        .scaledFont(size: 12, weight: .medium)
                        .foregroundStyle(Theme.foreground)
                }
            }
        }
        .padding(16)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay { RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(Theme.border, lineWidth: 0.5) }
    }

    private var daysToExam: Int? {
        let today = Calendar.current.startOfDay(for: Date())
        guard let exam = scope.compactMap(\.examDate).filter({ $0 >= today }).min() else { return nil }
        return Calendar.current.dateComponents([.day], from: today, to: exam).day
    }

    /// The 聽寫 days within two weeks.
    @ViewBuilder private var examCard: some View {
        let today = Calendar.current.startOfDay(for: Date())
        let soon = scope.compactMap { b -> (Book, Date)? in
            guard let d = b.examDate, d >= today, d <= today.addingTimeInterval(14 * 86_400) else { return nil }
            return (b, d)
        }.sorted { $0.1 < $1.1 }
        if !soon.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                ForEach(Array(soon.enumerated()), id: \.offset) { _, pair in
                    let b = pair.0
                    let days = Calendar.current.dateComponents([.day], from: today, to: pair.1).day ?? 0
                    HStack(spacing: 10) {
                        Image(systemName: "calendar")
                            .foregroundStyle(Color(hex: 0xD9541A))
                        VStack(alignment: .leading, spacing: 1) {
                            Text(days == 0 ? L("今日は聽寫の日") : L("聽寫まであと\(days)日"))
                                .scaledFont(size: 15, weight: .bold)
                                .foregroundStyle(Theme.foreground)
                            Text(b.title)
                                .scaledFont(size: 12.5)
                                .foregroundStyle(Theme.muted)
                                .lineLimit(1)
                        }
                        Spacer()
                        // The day before (and the day itself): 聽寫の練習 (owner 2026-11-29: 前日は「聽寫の練習」).
                        if days <= 1 {
                            Button { startDictation(b) } label: {
                                Text(L("聽寫の練習"))
                                    .scaledFont(size: 14, weight: .semibold)
                                    .foregroundStyle(.white)
                                    .padding(.horizontal, 14)
                                    .frame(minHeight: 36)
                                    .background(Color(hex: 0xD9541A), in: Capsule())
                            }
                            .buttonStyle(.plain)
                            .accessibilityIdentifier("bookreview.dictation")
                        }
                    }
                }
            }
            .padding(16)
            .background(Theme.card, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay { RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(Theme.border, lineWidth: 0.5) }
        }
    }

    private func startDictation(_ b: Book) {
        SoundService.shared.pon(open: true)
        quizTitle = b.title
        quiz = BookQuizModel(bookId: b.id, books: books, dex: dex, minutes: profile.dailyMinutes,
                             dailyLimit: profile.effectiveReviewLimit, dictation: true)
    }

    private var startButton: some View {
        Button {
            SoundService.shared.pon(open: true)
            quizTitle = scopeTitle
            if StudyFeature.enabled {
                // Never the word alone: each word asked with one of its chunks, at its stage (ReviewPlan).
                deep = StudyReviewModel(title: scopeTitle, books: scope, store: books, dex: dex,
                                        minutes: profile.dailyMinutes, dailyLimit: profile.effectiveReviewLimit, fast: false)
            } else {
                quiz = BookQuizModel(bookId: scopeId.isEmpty ? nil : scopeId, books: books, dex: dex,
                                     minutes: profile.dailyMinutes, dailyLimit: profile.effectiveReviewLimit)
            }
        } label: {
            Text(L("10問はじめる"))
                .scaledFont(size: 17, weight: .bold)
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity, minHeight: 54)
                .background(Theme.primary, in: Capsule())
        }
        .buttonStyle(.plain)
        .padding(.top, 4)
        .accessibilityIdentifier("bookreview.start")
    }

    private var emptyCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(L("まだ単語帳がありません"))
                .scaledFont(size: 18, weight: .bold)
                .foregroundStyle(Theme.foreground)
            Text(onBack == nil ? L("カメラを「文字」にして教科書や本の頁を撮ると、読み取った言葉がここで単語帳になります。")
                 : L("「文字で撮る」で教科書や本の頁を撮ると、読み取った言葉がここで単語帳になります。"))
                .scaledFont(size: 14)
                .foregroundStyle(Theme.muted)
                .fixedSize(horizontal: false, vertical: true)
            Button {
                if onBack != nil {
                    router.scanPagesFromStudy()
                } else {
                    router.cameraTextMode = true
                    router.tab = .camera
                }
            } label: {
                Label(L("文字で撮る"), systemImage: "text.viewfinder")
                    .scaledFont(size: 15, weight: .semibold)
                    .foregroundStyle(.white)
                    .padding(.horizontal, 18)
                    .frame(minHeight: 44)
                    .background(Theme.primary, in: Capsule())
            }
            .buttonStyle(.plain)
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }
}
