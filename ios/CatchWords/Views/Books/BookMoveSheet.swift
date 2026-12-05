import SwiftUI

/// 「ほかの単語帳にまとめる」 / 「ほかの単語帳に移す」 (owner 2026-12-05: 「図鑑を単語帳を作った後に他の単語帳に統合する
/// みたいな、その他の単語帳に追加し直すってボタンを作ってほしい。例えば今これ作った単語帳は、5-1 の単語帳に本当は入れる
/// べきだったんだけど、後からそれを直す機能がないからどうしようもない」).
///
/// The learner's other books, newest first, each with its cover and how many words it has; choosing one asks once (what
/// moves, and that a whole book is gone afterwards), then `BookStore.move` does it. The words keep everything of their
/// own — explanation, picture, reviews, printed number — and come in the other book in the textbook's order.
struct BookMoveSheet: View {
    let sourceId: String
    /// The words to move; nil: the whole book.
    let stickerIds: [String]?
    /// Done: the book the words went into (nil: cancelled).
    let onDone: (_ targetId: String?) -> Void

    @Environment(BookStore.self) private var store
    @Environment(AppRouter.self) private var router
    @State private var asking: Book?
    @State private var busy = false

    private var source: Book? { store.book(sourceId) }
    private var count: Int { stickerIds?.count ?? source?.entries.count ?? 0 }
    private var whole: Bool { stickerIds == nil || count == (source?.entries.count ?? -1) }
    private var others: [Book] { store.books.filter { $0.id != sourceId } }

    var body: some View {
        NavigationStack {
            List {
                if let source {
                    Section {
                        HStack(spacing: 12) {
                            BookCoverView(book: source, width: 40, showsDue: false)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(source.title)
                                    .scaledFont(size: 16, weight: .semibold)
                                    .foregroundStyle(Theme.foreground)
                                    .lineLimit(2)
                                Text(whole ? L("\(count)語をまとめて移します") : L("\(count)語を移します"))
                                    .scaledFont(size: 13)
                                    .foregroundStyle(Theme.muted)
                            }
                        }
                        .listRowBackground(Theme.card)
                    } header: {
                        Text(L("移す言葉"))
                    }
                }
                Section {
                    if others.isEmpty {
                        Text(L("ほかの単語帳がありません"))
                            .scaledFont(size: 15)
                            .foregroundStyle(Theme.muted)
                            .listRowBackground(Theme.card)
                    }
                    ForEach(others) { b in
                        Button { asking = b } label: {
                            HStack(spacing: 12) {
                                BookCoverView(book: b, width: 40, showsDue: false)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(b.title)
                                        .scaledFont(size: 16, weight: .semibold)
                                        .foregroundStyle(Theme.foreground)
                                        .lineLimit(2)
                                    Text(L("\(b.entries.count)語"))
                                        .scaledFont(size: 13)
                                        .foregroundStyle(Theme.muted)
                                }
                                Spacer(minLength: 8)
                                Image(systemName: "chevron.right")
                                    .font(.system(size: 13, weight: .semibold))
                                    .foregroundStyle(Theme.muted.opacity(0.6))
                            }
                            .contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                        .disabled(busy)
                        .listRowBackground(Theme.card)
                        .accessibilityIdentifier("bookmove.target")
                    }
                } header: {
                    Text(L("移す先の単語帳"))
                } footer: {
                    Text(L("言葉の解説・絵・復習の記録・番号はそのまま移ります。番号のある言葉は、移す先の単語帳の中で番号順に並びます。"))
                }
            }
            .listStyle(.insetGrouped)
            .scrollContentBackground(.hidden)
            .background(Theme.background.ignoresSafeArea())
            .navigationTitle(whole ? L("ほかの単語帳にまとめる") : L("ほかの単語帳に移す"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(L("キャンセル")) { onDone(nil) }
                        .disabled(busy)
                }
            }
            .overlay {
                if busy {
                    ProgressView()
                        .controlSize(.large)
                        .padding(28)
                        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                }
            }
            .confirmationDialog(confirmTitle, isPresented: Binding(get: { asking != nil }, set: { if !$0 { asking = nil } }),
                                titleVisibility: .visible, presenting: asking) { target in
                Button(whole ? L("まとめる") : L("移す")) { move(to: target) }
                Button(L("キャンセル"), role: .cancel) {}
            } message: { _ in
                if whole, let source {
                    Text(L("移した後、「\(source.title)」は単語帳の棚からなくなります。"))
                }
            }
        }
        .interactiveDismissDisabled(busy)
    }

    private var confirmTitle: String {
        guard let target = asking else { return "" }
        return count == 1 ? L("この言葉を「\(target.title)」に移しますか？") : L("\(count)語を「\(target.title)」に移しますか？")
    }

    private func move(to target: Book) {
        asking = nil
        busy = true
        Task {
            let failure = await store.move(stickerIds, from: sourceId, to: target.id)
            busy = false
            if let failure {
                router.showNotice(failure)
                Haptics.warning()
            } else {
                Haptics.success()
                router.showNotice(L("「\(target.title)」に移しました"))
                onDone(target.id)
            }
        }
    }
}
