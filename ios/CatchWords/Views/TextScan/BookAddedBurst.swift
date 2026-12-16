import QuartzCore
import SwiftUI

/// 「単語帳に追加しました」 (owner 2026-12-06: 「単語に追加する何か動きや音がほしい。アニメーションを単語帳に追加しました
/// っていう何かエフェクトアニメーションや音声が欲しい」): over the scan screen the book the words went into comes up in the
/// middle, the words rise from the list one after another in arcs and drop into it — at each one the book gives a little
/// bump, a tick sounds and its count goes up — then 「単語帳に追加しました」 with a chime. About two seconds; a tap ends it
/// at once. Then the camera is back in 文字 for the next page.
struct BookAddedBurst: View {
    struct Added: Equatable {
        let bookId: String
        /// The book's name as the scan screen showed it.
        let title: String
        /// The words added, in the list's order.
        let words: [String]
        let stickerIds: [String]
    }

    let added: Added
    /// UI previews: the last moment, held (nothing plays, `onDone` is never called).
    var frozen = false
    let onDone: () -> Void

    @Environment(BookStore.self) private var books: BookStore?
    @Environment(\.appReduceMotion) private var reduceMotion

    @State private var shown = false
    /// How many words have set off for the book, and how many are in.
    @State private var launched = 0
    @State private var arrived = 0
    @State private var bump = 0
    @State private var finished = false
    @State private var closed = false

    /// At most this many words fly; with more, each one that lands counts in its share of the rest.
    private static let flying = 8
    /// One word's flight (s), and the time between two setting off.
    private static let flight = 0.56
    private static let gap = 0.09
    private static let coverWidth: CGFloat = 118

    private var chips: [String] { Array(added.words.prefix(Self.flying)) }
    private var total: Int { max(added.stickerIds.count, chips.count) }

    /// The count shown so far: all of it once every word is in.
    private var counted: Int {
        guard !chips.isEmpty else { return total }
        if arrived >= chips.count { return total }
        return Int((Double(total) * Double(arrived) / Double(chips.count)).rounded())
    }

    var body: some View {
        GeometryReader { geo in
            let size = geo.size
            let target = CGPoint(x: size.width / 2, y: size.height * 0.4)
            ZStack {
                Color.black.opacity(shown ? 0.62 : 0)
                    .ignoresSafeArea()
                book
                    .scaleEffect(shown ? 1 : 0.86)
                    .opacity(shown ? 1 : 0)
                    .position(target)
                caption
                    .opacity(finished ? 1 : 0)
                    .offset(y: finished ? 0 : 10)
                    .position(x: size.width / 2, y: target.y + Self.coverWidth * 2 / 3 + 64)
                ForEach(Array(chips.enumerated()), id: \.offset) { i, word in
                    chip(word)
                        .modifier(ArcFlight(t: i < launched ? 1 : 0, from: start(i, in: size), to: target,
                                            lift: size.height * 0.16))
                        .opacity(i < arrived ? 0 : 1)
                }
            }
        }
        .contentShape(Rectangle())
        .onTapGesture { close() }
        .task { await run() }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(L("単語帳に追加しました"))
        .accessibilityAddTraits(.isButton)
    }

    // MARK: The book and the words

    /// The book as it is now, its count going up as the words land (the shelf's book before this page, and as many
    /// entries again as are counted in).
    private var book: some View {
        let before = books?.book(added.bookId)
        let kept = (before?.entries ?? []).filter { !added.stickerIds.contains($0.stickerId) }
        let landing = (0..<counted).map { Book.Entry(stickerId: "new-\($0)", cropPath: nil, position: kept.count + $0) }
        let shownBook = Book(id: added.bookId, title: before?.title ?? added.title, coverPath: before?.coverPath,
                             coverColor: before?.coverColor, entries: kept + landing)
        return BookCoverView(book: shownBook, width: Self.coverWidth, showsDue: false)
            .overlay(alignment: .topTrailing) {
                if counted > 0 {
                    Text(verbatim: "+\(counted)")
                        .font(.system(size: 15, weight: .bold).monospacedDigit())
                        .foregroundStyle(.white)
                        .contentTransition(.numericText())
                        .padding(.horizontal, 8)
                        .frame(minWidth: 30, minHeight: 26)
                        .background(Theme.primary, in: Capsule())
                        .shadow(color: .black.opacity(0.3), radius: 2, y: 1)
                        .offset(x: 12, y: -11)
                        .transition(.scale(scale: 0.4).combined(with: .opacity))
                }
            }
            .animation(.spring(response: 0.25, dampingFraction: 0.7), value: counted)
            .keyframeAnimator(initialValue: CGFloat(1), trigger: bump) { content, s in
                content.scaleEffect(s)
            } keyframes: { _ in
                CubicKeyframe(1.07, duration: 0.07)
                SpringKeyframe(1, duration: 0.32, spring: .init(response: 0.3, dampingRatio: 0.5))
            }
    }

    private var caption: some View {
        VStack(spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(Theme.primaryBright)
                Text(L("単語帳に追加しました"))
                    .scaledFont(size: 20, weight: .bold)
                    .foregroundStyle(.white)
            }
            Text(L("「\(added.title)」に\(total)語"))
                .scaledFont(size: 15, weight: .medium)
                .foregroundStyle(.white.opacity(0.78))
                .lineLimit(1)
                .truncationMode(.middle)
        }
        .padding(.horizontal, 24)
    }

    private func chip(_ word: String) -> some View {
        Text(verbatim: word)
            .font(.system(size: 21, weight: .semibold))
            .taiwanGlyphs()
            .foregroundStyle(Theme.foreground)
            .lineLimit(1)
            .padding(.horizontal, 14)
            .frame(minHeight: 40)
            .background(Theme.card, in: Capsule())
            .shadow(color: .black.opacity(0.25), radius: 6, y: 3)
            .fixedSize()
    }

    /// Where a word sets off: across the list's place, low on the screen, a little up and down so they don't line up.
    private func start(_ i: Int, in size: CGSize) -> CGPoint {
        let n = max(1, chips.count - 1)
        let spread = chips.count == 1 ? 0.5 : 0.22 + 0.56 * Double(i) / Double(n)
        return CGPoint(x: size.width * spread, y: size.height * 0.8 + (i.isMultiple(of: 2) ? 0 : 26))
    }

    // MARK: Time

    private func run() async {
        if frozen {
            (shown, launched, arrived, finished) = (true, chips.count, chips.count, true)
            return
        }
        withAnimation(reduceMotion ? .easeOut(duration: 0.2) : .spring(response: 0.42, dampingFraction: 0.8)) {
            shown = true
        }
        guard !reduceMotion, !chips.isEmpty else {
            arrived = chips.count
            await finish()
            return
        }
        try? await Task.sleep(for: .milliseconds(240))
        for i in chips.indices {
            guard !closed else { return }
            // The tick is started by the sound queue at the landing, on time even if the main thread is busy then.
            SoundService.shared.playLayered([.c6Tick1, .c6Tick2, .c6Tick3][i % 3], at: CACurrentMediaTime() + Self.flight,
                                            volume: 0.8)
            withAnimation(.timingCurve(0.42, 0, 0.72, 1, duration: Self.flight)) { launched = i + 1 }
            Task {
                try? await Task.sleep(for: .seconds(Self.flight))
                land()
            }
            if i < chips.count - 1 { try? await Task.sleep(for: .seconds(Self.gap)) }
        }
        try? await Task.sleep(for: .seconds(Self.flight + 0.08))
        await finish()
    }

    private func land() {
        guard !closed else { return }
        arrived += 1
        bump += 1
        Haptics.selection()
    }

    private func finish() async {
        guard !closed else { return }
        SoundService.shared.playLayered(.c6NewBadge)
        Haptics.success()
        withAnimation(.spring(response: 0.36, dampingFraction: 0.82)) { finished = true }
        try? await Task.sleep(for: .seconds(1.0))
        close()
    }

    private func close() {
        guard !closed else { return }
        closed = true
        onDone()
    }
}

/// A word's way into the book: up from the list and down into the cover along a curve, getting smaller as it goes in.
private struct ArcFlight: ViewModifier, Animatable {
    var t: CGFloat
    let from: CGPoint
    let to: CGPoint
    /// How far above the higher end the curve rises.
    let lift: CGFloat

    var animatableData: CGFloat {
        get { t }
        set { t = newValue }
    }

    func body(content: Content) -> some View {
        let c = CGPoint(x: (from.x + to.x) / 2, y: min(from.y, to.y) - lift)
        let u = 1 - t
        let x = u * u * from.x + 2 * u * t * c.x + t * t * to.x
        let y = u * u * from.y + 2 * u * t * c.y + t * t * to.y
        return content
            .scaleEffect(1 - 0.62 * t * t)
            .opacity(t < 0.06 ? Double(t / 0.06) : (t > 0.88 ? Double((1 - t) / 0.12) : 1))
            .position(x: x, y: y)
    }
}

/// Over the viewfinder after a page's words went in (the camera stays in 文字 for the next page): 「「title」に n語 開く ›」,
/// which opens the book on the 図鑑 tab's shelf. It goes by itself after a while.
struct BookAddedNote: View {
    struct Item: Equatable, Identifiable {
        let id = UUID()
        let bookId: String
        let title: String
        let count: Int
    }

    let item: Item
    let onOpen: () -> Void

    var body: some View {
        VStack {
            Button(action: onOpen) {
                HStack(spacing: 8) {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(Theme.primaryBright)
                    Text(L("「\(item.title)」に\(item.count)語"))
                        .scaledFont(size: 14, weight: .medium)
                        .foregroundStyle(.white)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Text(L("開く"))
                        .scaledFont(size: 14, weight: .bold)
                        .foregroundStyle(Theme.primaryBright)
                    Image(systemName: "chevron.right")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(Theme.primaryBright)
                }
                .padding(.leading, 12)
                .padding(.trailing, 14)
                .frame(minHeight: 40)
                .background(Theme.toastInk.opacity(0.88), in: Capsule())
            }
            .buttonStyle(PressableStyle(scale: 0.96))
            .accessibilityIdentifier("textscan.added")
            .padding(.top, 60)
            .padding(.horizontal, 24)
            Spacer()
        }
    }
}
