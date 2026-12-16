import SwiftUI

/// 学習's top: つづきから (the next step, one big button) and コース — Level › volume › lessons, each lesson's steps
/// passed and its lock (owner 2026-12-10). Shown only when the course has material (the owner's own rows).
struct CourseSection: View {
    @Environment(BookStore.self) private var books
    @Environment(DexStore.self) private var dex
    @State private var store = CourseStore.shared
    @State private var opened: CourseLesson?
    @State private var unlocking: CourseLesson?
    /// The volume's whole book (its words with no lesson too), from the volume's heading.
    @State private var bookOpened: OpenedBook?

    struct OpenedBook: Identifiable { let id: String }

    var body: some View {
        Group {
            if store.hasLoaded, !store.lessons.isEmpty {
                let progress = store.progress
                VStack(alignment: .leading, spacing: 14) {
                    continueCard(progress)
                    Text(L("コース"))
                        .scaledFont(size: 22, weight: .heavy)
                        .foregroundStyle(Theme.foreground)
                        .padding(.top, 8)
                    ForEach(store.volumes) { volume in volumeCard(volume, progress: progress) }
                }
            }
        }
        .task {
            store.adopt(books.books)
            await store.load()
            await books.load()
            store.adopt(books.books)
            await store.makePending(books: books, dex: dex)
            store.adopt(books.books)
        }
        .onChange(of: books.books) { _, now in store.adopt(now) }
        .sheet(item: $bookOpened) { opened in
            NavigationStack {
                BookPageView(bookId: opened.id) { bookOpened = nil }
            }
        }
        .fullScreenCover(item: $opened) { CourseLessonView(place: $0.place) }
        .confirmationDialog(L("この課を先に開けますか？"), isPresented: Binding(
            get: { unlocking != nil }, set: { if !$0 { unlocking = nil } }
        ), titleVisibility: .visible) {
            Button(L("先に開ける")) {
                guard let l = unlocking else { return }
                Task { await store.unlock(l.place) }
            }
            Button(L("キャンセル"), role: .cancel) {}
        } message: {
            Text(L("授業が先に進んだ時に。前の課のテストは、あとからでも受けられます。"))
        }
    }

    // MARK: つづきから

    @ViewBuilder private func continueCard(_ progress: CourseProgress) -> some View {
        if let next = progress.next {
            Button {
                SoundService.shared.pon(open: true)
                Haptics.selection()
                opened = next.lesson
            } label: {
                VStack(alignment: .leading, spacing: 12) {
                    Text(L("つづきから"))
                        .scaledFont(size: 13, weight: .bold)
                        .foregroundStyle(.white.opacity(0.85))
                    VStack(alignment: .leading, spacing: 4) {
                        Text(verbatim: "\(next.lesson.place.volume) · \(Self.lessonName(next.lesson.place.lesson))")  // lang-ok: numbers and the app's own 「第n課」
                            .scaledFont(size: 14, weight: .semibold)
                            .foregroundStyle(.white.opacity(0.85))
                        Text(Self.title(next.lesson))  // lang-ok: the textbook's own title (the language learned)
                            .scaledFont(size: 26, weight: .heavy)
                            .foregroundStyle(.white)
                            .lineLimit(2)
                            .minimumScaleFactor(0.8)
                            .taiwanGlyphs()
                    }
                    HStack(spacing: 10) {
                        Label(next.step.title, systemImage: next.step.icon)
                            .scaledFont(size: 15, weight: .semibold)
                            .foregroundStyle(.white)
                        Spacer(minLength: 8)
                        HStack(spacing: 4) {
                            Text(L("はじめる"))
                            Image(systemName: "chevron.right").font(.system(size: 12, weight: .bold))
                        }
                        .scaledFont(size: 15, weight: .bold)
                        .foregroundStyle(Theme.primaryDeep)
                        .padding(.horizontal, 16)
                        .frame(minHeight: 40)
                        .background(Capsule().fill(.white))
                    }
                }
                .padding(18)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 28, style: .continuous).fill(Theme.brandGradient))
                .shadow(color: Theme.primary.opacity(0.25), radius: 14, y: 6)
                .contentShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
            }
            .buttonStyle(PressableStyle(scale: 0.98))
            .accessibilityIdentifier("course.continue")
        } else {
            HStack(spacing: 12) {
                Image(systemName: "checkmark.seal.fill")
                    .font(.system(size: 22, weight: .semibold))
                    .foregroundStyle(Theme.ok)
                Text(L("送られた課は、すべて合格しました。次の課の頁を送ると、ここに続きが出ます。"))
                    .scaledFont(size: 15, weight: .semibold)
                    .foregroundStyle(Theme.foreground)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(18)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 28, style: .continuous).fill(Theme.card))
        }
    }

    // MARK: コース

    private func volumeCard(_ volume: CourseVolume, progress: CourseProgress) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            volumeHeading(volume, progress: progress)
            ForEach(Array(volume.lessons.enumerated()), id: \.element.id) { i, lesson in
                if i > 0 { Divider().overlay(Theme.border).padding(.leading, 66) }
                lessonRow(lesson, progress: progress)
            }
        }
        .padding(.bottom, 6)
        .background(RoundedRectangle(cornerRadius: 24, style: .continuous).fill(Theme.card))
        .shadow(color: .black.opacity(0.05), radius: 10, y: 3)
    }

    /// The volume's heading: the textbook's own cover when the learner photographed it (owner 2026-12-10: 「コースの見出し
    /// に5-1の教科書の表紙を使って」), its name and Level, how far the lessons have come, and the whole book.
    @ViewBuilder private func volumeHeading(_ volume: CourseVolume, progress: CourseProgress) -> some View {
        let book = books.volumeBook(level: volume.level, part: volume.part)
        let cleared = volume.lessons.filter(progress.isCleared).count
        HStack(alignment: .center, spacing: 14) {
            if let book {
                BookCoverView(book: book, width: 58, showsDue: false)
                    .padding(.trailing, 4)
                    .accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: 4) {
                Text(L("レベル\(volume.level)"))
                    .scaledFont(size: 13, weight: .bold)
                    .foregroundStyle(Theme.primaryInk)
                Text(verbatim: CourseStore.volumeTitle(level: volume.level, part: volume.part))
                    .scaledFont(size: book == nil ? 17 : 19, weight: .heavy)
                    .foregroundStyle(Theme.foreground)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                    .taiwanGlyphs()
                Text(L("\(volume.lessons.count)課 · 合格 \(cleared)"))
                    .scaledFont(size: 13, weight: .semibold)
                    .foregroundStyle(Theme.muted)
            }
            Spacer(minLength: 8)
            if let book {
                Button {
                    Haptics.selection()
                    bookOpened = OpenedBook(id: book.id)
                } label: {
                    HStack(spacing: 4) {
                        Text(L("全部の語"))
                        Image(systemName: "chevron.right").font(.system(size: 11, weight: .bold))
                    }
                    .scaledFont(size: 13, weight: .bold)
                    .foregroundStyle(Theme.primaryInk)
                    .padding(.horizontal, 12)
                    .frame(minHeight: 34)
                    .background(Capsule().fill(Theme.inset))
                }
                .buttonStyle(PressableStyle(scale: 0.96))
                .accessibilityIdentifier("course.volume.book")
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 16)
        .padding(.bottom, 10)
    }

    /// A lesson's title: the textbook's, or — a lesson taken from the learner's photographed book, whose title the
    /// pages did not give — its words' count.
    static func title(_ lesson: CourseLesson) -> String {
        if !lesson.title.isEmpty { return lesson.title }
        let n = lesson.words?.book?.stickerIds.count ?? 0
        return L("単語 \(n)語")
    }

    private func lessonRow(_ lesson: CourseLesson, progress: CourseProgress) -> some View {
        let open = progress.isOpen(lesson)
        let cleared = progress.isCleared(lesson)
        // What comes next in an open lesson (「2/2」 said little: passed of what?).
        let next = open && !cleared
            ? progress.activeSteps(lesson).first { !progress.hasPassed($0, at: lesson.place) } : nil
        return Button {
            if open {
                SoundService.shared.pon(open: true)
                Haptics.selection()
                opened = lesson
            } else {
                Haptics.warning()
            }
        } label: {
            HStack(spacing: 14) {
                ZStack {
                    Circle().fill(cleared ? Theme.primary : (open ? Theme.inset : Theme.surface2))
                    if cleared {
                        Image(systemName: "checkmark").font(.system(size: 15, weight: .heavy)).foregroundStyle(.white)
                    } else if open {
                        Text(verbatim: "\(lesson.place.lesson)")  // lang-ok: a number
                            .scaledFont(size: 16, weight: .heavy)
                            .foregroundStyle(Theme.primaryInk)
                    } else {
                        Image(systemName: "lock.fill").font(.system(size: 13, weight: .bold)).foregroundStyle(Theme.muted)
                    }
                }
                .frame(width: 36, height: 36)
                VStack(alignment: .leading, spacing: 3) {
                    Text(Self.lessonName(lesson.place.lesson))  // lang-ok: the app's own 「第n課」
                        .scaledFont(size: 12, weight: .bold)
                        .foregroundStyle(Theme.muted)
                    Text(Self.title(lesson))  // lang-ok: the textbook's own title (the language learned)
                        .scaledFont(size: 17, weight: .bold)
                        .foregroundStyle(open ? Theme.foreground : Theme.muted)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                        .taiwanGlyphs()
                    if !lesson.topic.isEmpty {
                        Text(lesson.topic)  // lang-ok: written in the owner's language when the page was read
                            .scaledFont(size: 13)
                            .foregroundStyle(Theme.muted)
                            .lineLimit(1)
                    }
                }
                Spacer(minLength: 8)
                if let next {
                    Text(L("次の段：\(next.title)"))
                        .scaledFont(size: 12.5, weight: .bold)
                        .foregroundStyle(Theme.primaryInk)
                        .lineLimit(1)
                        .fixedSize()
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(Capsule().fill(Theme.inset))
                }
                Image(systemName: "chevron.right")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(Theme.muted.opacity(open ? 0.7 : 0.3))
            }
            .padding(.horizontal, 16)
            .frame(minHeight: 68)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .simultaneousGesture(LongPressGesture(minimumDuration: 0.5).onEnded { _ in
            guard !open else { return }
            Haptics.selection()
            unlocking = lesson
        })
        .accessibilityIdentifier("course.lesson.\(lesson.place.lesson)")
    }

    /// 「第1課」 in the reader's language.
    static func lessonName(_ n: Int) -> String { L("第\(n)課") }
}
