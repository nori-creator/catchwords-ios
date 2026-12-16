import SwiftUI

/// 予習・ファスト (owner 2026-12-05〜06; 第8版 「このデザインいい」, 案 A 幕が下りる): a book's words, one full screen each,
/// sent up like a feed. The first beat is the word alone; a moment later the picture is uncovered from the top and the word
/// settles at the foot of the poster. A tap opens the meaning, the nuance in one sentence and the way it is used most; the
/// next tap (or a swipe up) brings the next word. Nothing is graded or kept (owner 2026-12-05: 「わかったわからないはいらない。
/// あくまでもユーザーに意味を想像させることが目的」).
struct PreviewFastView: View {
    let title: String
    let words: [StudyWord]
    @Environment(\.dismiss) private var dismiss
    @State private var current: Int? = 0
    /// Each word's ground, from its picture (or its part of speech): read as the cards come near.
    @State private var grounds: [String: Color] = [:]
    @State private var images: [String: UIImage] = [:]

    var body: some View {
        GeometryReader { g in
            let size = CGSize(width: g.size.width, height: g.size.height + g.safeAreaInsets.top + g.safeAreaInsets.bottom)
            ZStack(alignment: .top) {
                Color.black.ignoresSafeArea()
                ScrollView(.vertical) {
                    LazyVStack(spacing: 0) {
                        ForEach(words.indices, id: \.self) { i in
                            let w = words[i]
                            PreviewFastCard(word: w, index: i, isCurrent: current == i,
                                            ground: grounds[w.id] ?? Color(uiColor: StudyGround.ground(for: w.kinds.first)),
                                            image: images[w.id], screen: size, insets: g.safeAreaInsets) {
                                withAnimation(.easeInOut(duration: 0.5)) { current = i + 1 }
                            }
                            .frame(width: size.width, height: size.height)
                            .id(i)
                        }
                        PreviewFastEnd(count: words.count, again: {
                            current = 0
                        }, close: { dismiss() })
                        .frame(width: size.width, height: size.height)
                        .id(words.count)
                    }
                    .scrollTargetLayout()
                }
                .scrollTargetBehavior(.paging)
                .scrollPosition(id: $current)
                .scrollIndicators(.hidden)
                .ignoresSafeArea()

                hud
            }
        }
        .task(id: current) { await readAround(current ?? 0) }
        .task { await WordPictures.shared.load(words.map(\.headword)) }
    }

    // MARK: The bar over the feed

    private var hud: some View {
        let n = min(current ?? 0, max(0, words.count - 1))
        let onEnd = (current ?? 0) >= words.count
        let ink: Color = onEnd ? Theme.foreground : .white
        return HStack(spacing: 12) {
            Button {
                SoundService.shared.stopSpeaking()
                dismiss()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(ink)
                    .frame(width: 40, height: 40)
                    .background(.ultraThinMaterial, in: Circle())
                    .environment(\.colorScheme, onEnd ? .light : .dark)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(L("閉じる"))
            .accessibilityIdentifier("previewfast.close")
            GeometryReader { bar in
                Capsule().fill(ink.opacity(0.3))
                    .overlay(alignment: .leading) {
                        Capsule().fill(ink)
                            .frame(width: bar.size.width * CGFloat(min(words.count, n + 1)) / CGFloat(max(1, words.count)))
                    }
            }
            .frame(height: 4)
            .animation(.easeOut(duration: 0.3), value: n)
            Text(verbatim: "\(min(words.count, n + 1)) / \(words.count)")
                .font(.system(size: 14, weight: .bold).monospacedDigit())
                .foregroundStyle(ink)
        }
        .padding(.horizontal, 16)
        .padding(.top, 6)
    }

    // MARK: Pictures and grounds, read near the card on screen

    private func readAround(_ i: Int) async {
        guard !words.isEmpty else { return }
        let lo = max(0, i - 1), hi = min(words.count - 1, i + 3)
        guard lo <= hi else { return }
        for k in lo...hi {
            let w = words[k]
            guard images[w.id] == nil, let p = WordPictures.shared.picture(w.headword), p.panels == 1,
                  let url = URL(string: p.url) else { continue }
            let key = p.path?.isEmpty == false ? p.path! : p.url
            // A 4コマ: the panel the word turns the story in (the 2×2 is too busy for a poster).
            let read: UIImage? = p.isComic
                ? await ComicStory.shared.keyImage(p, headword: w.headword)
                : await ImageCache.shared.load(url: url, key: key, maxPixel: 1400)
            guard let img = read else { continue }
            let ground = await Task.detached(priority: .userInitiated) { StudyGround.ground(of: img) }.value
            images[w.id] = img
            if let ground { grounds[w.id] = Color(uiColor: ground) }
        }
    }
}

/// One word's poster.
private struct PreviewFastCard: View {
    let word: StudyWord
    let index: Int
    let isCurrent: Bool
    let ground: Color
    let image: UIImage?
    let screen: CGSize
    let insets: EdgeInsets
    let next: () -> Void

    /// 0: the word alone, 1: the poster, 2: the meaning open.
    @State private var beat = 0
    @State private var hold: Task<Void, Never>?
    /// Counts the times the card came on screen: a reset meant for a card that has since come back is dropped.
    @State private var visit = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// How long the word stays alone (第8版: 0.8 s, Claude's pick among 0.5 / 0.8 / 1.2).
    private static let alone: Duration = .milliseconds(800)
    private static let settle = Animation.timingCurve(0.3, 0.72, 0.18, 1, duration: 0.8)

    private var hasPicture: Bool { image != nil }
    /// The headword's size from its number of characters alone (第8版: the widest at which characters and readings fit
    /// a 349-point line, 112 at most).
    private var wordSize: CGFloat {
        let n = CGFloat(max(1, word.headword.count))
        let width = min(screen.width, 430) - 44
        return min(112, floor(width / (1.555 * n - 0.06)))
    }
    private var bottom: CGFloat { max(insets.bottom, 20) }
    /// The square picture's height: the top of the screen, melting into the ground.
    private var pictureHeight: CGFloat { min(screen.width * 1.33, screen.height * 0.615) }

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            ground
            if let image {
                picture(image)
                curtain
            }
            wordBody(word)
                .padding(.horizontal, 22)
                .padding(.bottom, hasPicture ? bottom + 62 : 0)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: hasPicture ? .bottomLeading : .leading)
                .offset(y: hasPicture && beat == 0 ? -lift : 0)
            foot
            speaker
        }
        .frame(width: screen.width, height: screen.height)
        .clipped()
        .contentShape(Rectangle())
        .onTapGesture { tap() }
        .accessibilityElement(children: .contain)
        .accessibilityAction(named: Text(L("意味を見る"))) { tap() }
        .onChange(of: isCurrent, initial: true) { _, now in now ? land() : leave() }
    }

    /// How far the word stands above its place on the poster in the first beat: its middle at 54 % from the bottom.
    private var lift: CGFloat { max(0, screen.height * 0.54 - (bottom + 62 + wordSize / 2)) }

    // MARK: Layers

    private func picture(_ image: UIImage) -> some View {
        ZStack(alignment: .top) {
            Image(uiImage: image)
                .resizable()
                .aspectRatio(contentMode: .fill)
                .frame(width: max(screen.width, pictureHeight), height: pictureHeight)
                .frame(width: screen.width, height: pictureHeight)
                .clipped()
                .mask(LinearGradient(stops: [.init(color: .black, location: 0), .init(color: .black, location: 0.56),
                                             .init(color: .clear, location: 1)], startPoint: .top, endPoint: .bottom))
            LinearGradient(stops: [
                .init(color: Color(hex: 0x060A12).opacity(0.46), location: 0),
                .init(color: Color(hex: 0x060A12).opacity(0.12), location: 0.17),
                .init(color: .clear, location: 0.4),
                .init(color: Color(hex: 0x060A12).opacity(0.1), location: 0.7),
                .init(color: Color(hex: 0x060A12).opacity(0.34), location: 1),
            ], startPoint: .top, endPoint: .bottom)
            Color(hex: 0x060A12).opacity(beat == 2 ? 0.38 : 0)
                .animation(.easeOut(duration: 0.4), value: beat)
        }
        .frame(width: screen.width, height: screen.height, alignment: .top)
        .allowsHitTesting(false)
    }

    /// 案 A: a curtain of the picture's own colour drops with the word and uncovers the picture from the top.
    private var curtain: some View {
        let edge = screen.height * 0.28
        return VStack(spacing: 0) {
            LinearGradient(colors: [ground.opacity(0), ground], startPoint: .top, endPoint: .bottom)
                .frame(height: edge)
            ground.frame(height: screen.height)
        }
        .frame(width: screen.width, height: screen.height + edge, alignment: .top)
        .offset(y: beat == 0 ? -edge : screen.height)
        .frame(width: screen.width, height: screen.height, alignment: .top)
        .allowsHitTesting(false)
    }

    @ViewBuilder
    private func wordBody(_ w: StudyWord) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            tags
                .opacity(beat >= 1 ? 1 : 0)
                .animation(.easeOut(duration: 0.4).delay(beat == 1 ? 0.38 : 0), value: beat)
            ZhuyinWordView(headword: w.headword, zhuyin: w.zhuyin, size: wordSize, weight: .bold, color: .white,
                           readingColor: .white.opacity(0.8), pinyin: w.pinyin, language: "zh-TW")
                .shadow(color: .black.opacity(hasPicture ? 0.35 : 0), radius: 11, y: 2)
                .padding(.top, 12)
                .padding(.leading, -3)
                .accessibilityIdentifier("previewfast.word")
            if beat == 2 {
                answer(w)
                    .transition(.asymmetric(insertion: .opacity.combined(with: .offset(y: 14)), removal: .opacity))
            }
        }
        .foregroundStyle(.white)
    }

    @ViewBuilder private var tags: some View {
        HStack(spacing: 6) {
            ForEach(word.kinds.prefix(3), id: \.self) { k in
                HStack(spacing: 6) {
                    Circle().fill(k.ink).frame(width: 8, height: 8)
                        .overlay(Circle().strokeBorder(.white.opacity(0.92), lineWidth: 1.5))
                    Text(k.label).font(.system(size: 13, weight: .bold))
                }
                .tagCapsule()
            }
            if let r = word.register {
                Text(r == "written" ? L("書き言葉") : L("話し言葉"))
                    .font(.system(size: 13, weight: .bold))
                    .tagCapsule()
            }
        }
        .frame(height: 26)
        .lineLimit(1)
        .environment(\.colorScheme, .dark)
    }

    private func answer(_ w: StudyWord) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(w.meaning)  // lang-ok: ReaderLanguage.shown in StudyWord.make
                .font(.system(size: 38, weight: .heavy))
                .lineLimit(2)
                .minimumScaleFactor(0.6)
                .padding(.top, 10)
                .accessibilityIdentifier("previewfast.meaning")
            if let n = w.nuance {
                markedLine(ReaderLanguage.shown(n))
                    .font(.system(size: 17, weight: .medium))
                    .lineSpacing(4)
                    .lineLimit(3)
                    .padding(.top, 8)
            }
            if let c = w.chunk {
                chunkCard(c, headword: w.headword)
                    .padding(.top, 14)
            }
        }
    }

    /// A line with its key words (between `**`) in bold, underlined in white.
    private func markedLine(_ raw: String) -> Text {
        let pieces = raw.components(separatedBy: "**")
        guard pieces.count % 2 == 1 else { return Text(verbatim: pieces.joined()) }
        var out = AttributedString()
        for (i, p) in pieces.enumerated() {
            var a = AttributedString(p)
            if i % 2 == 1 {
                a.font = .system(size: 17, weight: .heavy)
                a.underlineStyle = Text.LineStyle(pattern: .solid, color: .white.opacity(0.6))
            }
            out += a
        }
        return Text(out)
    }

    /// 「よく使う形」: the chunk on a white card, its words in their parts of speech's colours, and its sound.
    private func chunkCard(_ c: UsageChunk, headword: String) -> some View {
        let head = c.headForm(headword)
        return HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 5) {
                Text(L("よく使う形"))
                    .font(.system(size: 11.5, weight: .bold))
                    .foregroundStyle(Theme.muted)
                ViewThatFits(in: .horizontal) {
                    chunkLine(c, head: head, size: 23)
                    chunkLine(c, head: head, size: 19)
                    chunkLine(c, head: head, size: 16)
                }
                if !c.ja.isEmpty {
                    Text(ReaderLanguage.shown(c.ja))
                        .font(.system(size: 14.5, weight: .medium))
                        .foregroundStyle(Theme.muted)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                }
            }
            Spacer(minLength: 0)
            Button { SoundService.shared.speak(c.text) } label: {
                Image(systemName: "speaker.wave.2.fill")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(Theme.primary)
                    .frame(width: 34, height: 34)
                    .background(Circle().fill(Theme.inset))
            }
            .buttonStyle(.plain)
            .accessibilityLabel(L("発音を聞く"))
        }
        .padding(.vertical, 10)
        .padding(.leading, 16)
        .padding(.trailing, 10)
        .frame(minHeight: 62)
        .background(RoundedRectangle(cornerRadius: 22, style: .continuous).fill(.white.opacity(0.96)))
        .environment(\.colorScheme, .light)
    }

    private func chunkLine(_ c: UsageChunk, head: String, size: CGFloat) -> some View {
        HStack(spacing: 2) {
            ForEach(Array(c.parts.enumerated()), id: \.offset) { _, p in
                let isHead = p.text.contains(head) || (!p.text.isEmpty && head.contains(p.text))
                let kind = ChunkKind(pos: p.pos)
                Text(verbatim: p.text)
                    .font(.system(size: size, weight: isHead || kind != .particle ? .bold : .semibold))
                    .foregroundStyle(isHead ? Theme.primary : (kind == .particle ? Theme.foreground : kind.ink))
                    .taiwanGlyphs(for: p.text)
            }
        }
        .lineLimit(1)
        .fixedSize()
    }

    private var foot: some View {
        ZStack(alignment: .leading) {
            Label(L("タップで意味"), systemImage: "hand.tap.fill")
                .opacity(beat == 1 ? 1 : 0)
            Label(L("上へ送ると、次の語"), systemImage: "arrow.up")
                .opacity(beat == 2 ? 1 : 0)
        }
        .font(.system(size: 13, weight: .bold))
        .labelStyle(FootLabelStyle())
        .foregroundStyle(.white)
        .animation(.easeOut(duration: 0.25), value: beat)
        .padding(.leading, 22)
        .padding(.bottom, bottom + 17)
        .allowsHitTesting(false)
        .environment(\.colorScheme, .dark)
    }

    private var speaker: some View {
        Button { SoundService.shared.speak(word.headword) } label: {
            Image(systemName: "speaker.wave.2.fill")
                .font(.system(size: 21, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 56, height: 56)
                .background(.ultraThinMaterial, in: Circle())
                .environment(\.colorScheme, .dark)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(L("発音を聞く"))
        .opacity(beat >= 1 ? 1 : 0)
        .scaleEffect(beat >= 1 ? 1 : 0.7)
        .animation(.spring(response: 0.4, dampingFraction: 0.8).delay(beat == 1 ? 0.38 : 0), value: beat)
        .allowsHitTesting(beat >= 1)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
        .padding(.trailing, 22)
        .padding(.bottom, bottom + 4)
    }

    // MARK: The beats

    private func land() {
        hold?.cancel()
        visit += 1
        var quiet = Transaction()
        quiet.disablesAnimations = true
        withTransaction(quiet) { beat = 0 }
        SoundService.shared.speak(word.headword)
        hold = Task {
            try? await Task.sleep(for: Self.alone)
            guard !Task.isCancelled else { return }
            show()
        }
    }

    private func leave() {
        hold?.cancel()
        let seen = visit
        Task {
            // Back to the first beat once it is off screen, without animating the way back.
            try? await Task.sleep(for: .milliseconds(650))
            guard visit == seen else { return }
            var quiet = Transaction()
            quiet.disablesAnimations = true
            withTransaction(quiet) { beat = 0 }
        }
    }

    private func show() {
        guard beat == 0 else { return }
        withAnimation(reduceMotion ? .easeOut(duration: 0.2) : Self.settle) { beat = 1 }
    }

    private func tap() {
        switch beat {
        case 0:
            hold?.cancel()
            show()
        case 1:
            Haptics.selection()
            withAnimation(.spring(response: 0.44, dampingFraction: 0.86)) { beat = 2 }
        default:
            next()
        }
    }
}

private extension View {
    func tagCapsule() -> some View {
        padding(.horizontal, 11)
            .padding(.vertical, 6)
            .foregroundStyle(.white)
            .background(.ultraThinMaterial, in: Capsule())
    }
}

private struct FootLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 6) {
            configuration.icon.font(.system(size: 12, weight: .bold))
            configuration.title
        }
        .lineLimit(1)
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .background(.ultraThinMaterial, in: Capsule())
    }
}

/// After the last word.
private struct PreviewFastEnd: View {
    let count: Int
    let again: () -> Void
    let close: () -> Void

    var body: some View {
        VStack(spacing: 14) {
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 44, weight: .semibold))
                .foregroundStyle(Theme.primary)
            Text(L("ここまでです"))
                .font(.system(size: 28, weight: .heavy))
                .foregroundStyle(Theme.foreground)
            Text(L("\(count)語の意味を想像してみました。"))
                .font(.system(size: 16))
                .foregroundStyle(Theme.muted)
                .multilineTextAlignment(.center)
            VStack(spacing: 10) {
                Button(action: again) {
                    Text(L("最初からもう一度"))
                        .font(.system(size: 17, weight: .semibold))
                        .frame(maxWidth: 260, minHeight: 52)
                        .foregroundStyle(.white)
                        .background(Capsule().fill(Theme.primary))
                }
                .buttonStyle(.plain)
                Button(action: close) {
                    Text(L("閉じる"))
                        .font(.system(size: 17, weight: .semibold))
                        .frame(maxWidth: 260, minHeight: 52)
                        .foregroundStyle(Theme.primaryInk)
                }
                .buttonStyle(.plain)
            }
            .padding(.top, 10)
        }
        .padding(.horizontal, 32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.background)
    }
}
