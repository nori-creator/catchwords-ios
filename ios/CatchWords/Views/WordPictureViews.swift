import SwiftUI

// 単語の絵 (Pro; owner 2026-11-29: 「すべての単語に画像をつけたい…すべての品詞に画像をつける」, 案 B と A). Every view here
// reads `WordPictures` itself: a screen holding one is not redrawn when another word's picture arrives, and with the
// pictures off (free, the UI tests) each draws nothing — or, on the word page, exactly what was there before.

/// A word's picture: kept on the phone under its storage path (`ImageCache`, like the photos), so it is read once.
struct WordPictureImage: View {
    let picture: WordPictures.Picture
    var contentMode: ContentMode = .fit
    /// The largest side it is drawn at when small (a row): a copy decoded at that size.
    var maxPoints: CGFloat? = nil

    var body: some View {
        if let path = picture.path, !path.isEmpty {
            StickerImage(path: path, url: URL(string: picture.url), contentMode: contentMode, maxPoints: maxPoints)
        } else {
            AsyncImage(url: URL(string: picture.url)) { phase in
                if let img = phase.image { img.resizable().aspectRatio(contentMode: contentMode) } else { Color.clear }
            }
        }
    }
}

/// A word's picture in a row: one picture, or the first panel of a row of panels.
struct WordPictureThumb: View {
    let picture: WordPictures.Picture?
    let making: Bool
    var side: CGFloat = 48

    var body: some View {
        ZStack(alignment: .leading) {
            RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Theme.border.opacity(0.35))
            if let picture {
                WordPictureImage(picture: picture, contentMode: .fill, maxPoints: side * Self.aspect(picture))
                    .frame(width: side * Self.aspect(picture), height: side)
            }
        }
        .frame(width: side, height: side, alignment: .leading)
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .waitBeam(making, cornerRadius: 10, small: true)
        .accessibilityHidden(true)
    }

    /// The picture's width for its height: one picture is square, two panels 21:9, three 4:1 (server `pictureAspect`).
    static func aspect(_ p: WordPictures.Picture) -> CGFloat {
        switch p.panels {
        case 1: 1
        case 2: 21.0 / 9.0
        default: 4
        }
    }
}

/// The phrases under a row of panels, one under each.
private struct WordPictureCaptions: View {
    let picture: WordPictures.Picture
    var size: CGFloat
    var color: Color

    var body: some View {
        HStack(spacing: 0) {
            ForEach(Array(picture.captions.prefix(picture.panels).enumerated()), id: \.offset) { _, c in
                Text(verbatim: c)
                    .scaledFont(size: size, weight: .semibold)
                    .foregroundStyle(color)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .frame(maxWidth: .infinity)
            }
        }
    }
}

/// 「絵を見る」: the whole picture, each panel's phrase under it.
struct WordPictureSheet: View {
    let picture: WordPictures.Picture

    var body: some View {
        VStack(spacing: 16) {
            Theme.surface2
                .aspectRatio(WordPictureThumb.aspect(picture), contentMode: .fit)
                .overlay { WordPictureImage(picture: picture) }
                .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
            if picture.panels > 1 {
                WordPictureCaptions(picture: picture, size: 17, color: Theme.foreground)
            } else if let c = picture.captions.first, !c.isEmpty {
                Text(verbatim: c).scaledFont(size: 20, weight: .semibold).foregroundStyle(Theme.foreground)
            }
            Spacer(minLength: 0)
        }
        .padding(20)
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }
}

/// A word's picture across the answer card of the wordbook review: one picture, or the panels with their phrases.
struct WordPictureStrip: View {
    let picture: WordPictures.Picture

    var body: some View {
        VStack(spacing: 6) {
            Color.white.opacity(0.06)
                .aspectRatio(WordPictureThumb.aspect(picture), contentMode: .fit)
                .overlay { WordPictureImage(picture: picture) }
                // Rounded on the picture itself (round the wider frame, a square picture kept its sharp corners).
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                .frame(maxWidth: .infinity, maxHeight: picture.panels == 1 ? 132 : nil)
                .accessibilityHidden(true)
            if picture.panels > 1 {
                WordPictureCaptions(picture: picture, size: 13, color: .white.opacity(0.85))
            }
        }
    }
}

// MARK: - The word page (案 A: 「単語の頁の写真の所に『絵を作る』。押すと枠に青白い光が走り…絵が出ます。気に入らなければ『作り直す』」)

/// The top of the word page for a word read from a page (no photo of its own): its picture in place of the characters'
/// crop once it has one, the blue-white light round the box while it is being made. `headword` nil (a word with its own
/// photo, or the selfie side): only `fallback`, the store not even read.
struct WordPictureHero<Fallback: View>: View {
    let headword: String?
    @ViewBuilder let fallback: Fallback

    var body: some View {
        if let headword {
            let pictures = WordPictures.shared
            let picture = pictures.picture(headword)
            Group {
                if let picture {
                    WordPictureCard(picture: picture)
                        .transition(.opacity)
                } else {
                    fallback
                }
            }
            .animation(.easeInOut(duration: 0.4), value: picture?.url)
            .waitBeam(pictures.shows && pictures.making.contains(headword), cornerRadius: 28)
        } else {
            fallback
        }
    }
}

/// A word read from a page that has no picture: its characters set large in the Taiwan shapes, on the card the picture
/// would fill (owner 2026-12-06: 「カメラモードで撮った画像の中の一部を使うのではなくて、普通に文字を書いてほしい」 — the
/// characters cut from the photo were hard to read). As large as the card allows: one or two characters about half its
/// height, a long word across its width.
struct WordGlyphCard: View {
    let headword: String

    var body: some View {
        Theme.card
            .aspectRatio(1.3, contentMode: .fit)
            .overlay {
                GeometryReader { g in
                    let count = CGFloat(max(1, headword.count))
                    let size = min(g.size.height * 0.46, g.size.width * 0.8 / count)
                    Text(verbatim: headword)
                        .font(.system(size: max(24, size), weight: .medium))
                        .foregroundStyle(Theme.foreground)
                        .lineLimit(1)
                        .minimumScaleFactor(0.4)
                        .taiwanGlyphs()
                        .padding(.horizontal, 16)
                        .frame(width: g.size.width, height: g.size.height)
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(verbatim: headword))
    }
}

/// The picture as the page's photo card (rounded and shadowed by the hero around it), the phrases under its panels.
private struct WordPictureCard: View {
    let picture: WordPictures.Picture

    var body: some View {
        VStack(spacing: 0) {
            Theme.surface2
                .aspectRatio(WordPictureThumb.aspect(picture), contentMode: .fit)
                .overlay { WordPictureImage(picture: picture).allowsHitTesting(false) }
            if picture.panels > 1 {
                WordPictureCaptions(picture: picture, size: 15, color: Theme.foreground)
                    .padding(.vertical, 10)
                    .padding(.horizontal, 6)
            }
        }
        .background(Theme.card)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(picture.captions.joined(separator: "、"))
    }
}

/// The word page's picture controls, over the bottom of the photo: 「絵を作る」 when there is none, 「絵を作っています…」
/// while it is made, and a small round button (the photo's other corner buttons' look) to make it again.
struct WordPictureHeroControls: View {
    let job: WordPictures.Job
    /// 話で見る (a 4コマ, 2026-12-07): the story one panel at a time, in a sheet. The page shows the 2×2 without captions.
    @State private var story = false

    var body: some View {
        let pictures = WordPictures.shared
        if pictures.shows {
            let shown = pictures.picture(job.headword)
            let has = shown != nil
            let making = pictures.making.contains(job.headword)
            // Bottom: the remake button fills the photo (to reach its top corner), and a centred stack then put the
            // capsule in the middle of the picture — 話で見る covered the 4コマ's middle (CI 2026-12-07).
            ZStack(alignment: .bottom) {
                if making {
                    pill(icon: nil, text: L("絵を作っています…"))
                        .frame(maxWidth: .infinity)
                        .padding(.bottom, 12)
                        .accessibilityIdentifier("detail.picture.making")
                } else if !has {
                    if pictures.limitedToday {
                        pill(icon: nil, text: L("今日の絵はここまでです。明日また作れます。"))
                            .frame(maxWidth: .infinity)
                            .padding(.horizontal, 16)
                            .padding(.bottom, 12)
                    } else {
                        Button {
                            Haptics.selection()
                            pictures.make(job)
                        } label: {
                            pill(icon: "wand.and.stars", text: L("絵を作る"))
                                .frame(minHeight: 44)
                                .contentShape(Capsule())
                        }
                        .buttonStyle(PressableStyle(scale: 0.94))
                        .frame(maxWidth: .infinity)
                        .padding(.bottom, 6)
                        .accessibilityIdentifier("detail.picture.make")
                    }
                } else if shown?.isComic == true {
                    Button {
                        Haptics.selection()
                        story = true
                    } label: {
                        pill(icon: "book.pages", text: L("話で見る"))
                            .frame(minHeight: 44)
                            .contentShape(Capsule())
                    }
                    .buttonStyle(PressableStyle(scale: 0.94))
                    .frame(maxWidth: .infinity)
                    .padding(.bottom, 6)
                    .accessibilityIdentifier("detail.picture.story")
                }
                if has && !making {
                    Menu {
                        Button {
                            var again = job
                            again.force = true
                            pictures.make(again)
                        } label: {
                            Label(L("絵を作り直す"), systemImage: "wand.and.stars")
                        }
                        .disabled(pictures.limitedToday)
                        // The developer first (2026-12-07): a 4コマ whatever the plan would choose.
                        if AdminAccess.shared.isAdmin {
                            Button {
                                var again = job
                                again.force = true
                                again.comic = true
                                pictures.make(again)
                            } label: {
                                Label(L("4コマで作り直す"), systemImage: "square.grid.2x2")
                            }
                        }
                    } label: {
                        Image(systemName: "wand.and.stars")
                            .font(.system(size: 13, weight: .bold))
                            .foregroundStyle(.white)
                            .frame(width: 30, height: 30)
                            .background(.black.opacity(0.45), in: Circle())
                            .frame(width: 44, height: 44)
                            .contentShape(Circle())
                    }
                    .padding(2)
                    .accessibilityLabel(L("絵を作り直す"))
                    .accessibilityIdentifier("detail.picture.remake")
                    // On the picture's top corner, as 「元の写真」 is on a photo's: at the bottom it covered the last
                    // panel's phrase (CI 2026-11-29, 很少).
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                }
            }
            // Over the whole photo: the capsule along the bottom, the round button in the top right corner. Only the
            // buttons take touches; the rest of the photo keeps its own (the tap, the long press, the swipe).
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
            .animation(.easeInOut(duration: 0.25), value: making)
            .animation(.easeInOut(duration: 0.25), value: has)
            // A page opened from anywhere (not only its wordbook, which reads its words' pictures) reads this one's.
            .task(id: job.headword) { await pictures.load([job.headword]) }
            .sheet(isPresented: $story) {
                if let shown { WordStorySheet(picture: shown, headword: job.headword) }
            }
        }
    }

    /// The dark capsule of the photo's hints (「タップで自撮りへ」), white on it.
    private func pill(icon: String?, text: String) -> some View {
        HStack(spacing: 6) {
            if let icon { Image(systemName: icon).font(.system(size: 13, weight: .bold)) }
            Text(text)
                .scaledFont(size: 14, weight: .semibold)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(.black.opacity(0.55), in: Capsule())
    }
}

/// A question's picture (the wordbook review, the chunk review, the lesson's test): the word's generated picture (owner
/// 2026-12-10: 「画像も撮った画像ではなく画像生成のものにして」), or a 4コマ's key panel. With `revealsWord` (after the
/// answer) a word without a picture shows its characters instead; before it, nothing (the characters are the answer).
/// Hidden where the room the answer leaves is too small to make it out.
struct WordPictureStage: View {
    let headword: String
    var revealsWord = false

    var body: some View {
        let p = WordPictures.shared.picture(headword)
        GeometryReader { g in
            if g.size.height >= 96 {
                if let p {
                    let aspect = p.isComic ? 1 : WordPictureThumb.aspect(p)
                    let h = min(g.size.height, g.size.width / aspect)
                    image(p)
                        .frame(width: h * aspect, height: h)
                        .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
                        .shadow(color: .black.opacity(0.08), radius: 14, y: 6)
                        .frame(width: g.size.width, height: g.size.height)
                } else if revealsWord {
                    let h = min(g.size.height, g.size.width / 1.3)
                    WordGlyphCard(headword: headword)
                        .frame(width: h * 1.3, height: h)
                        .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
                        .overlay {
                            RoundedRectangle(cornerRadius: 24, style: .continuous).strokeBorder(Theme.border, lineWidth: 1)
                        }
                        .frame(width: g.size.width, height: g.size.height)
                }
            }
        }
        .task(id: p?.path ?? p?.url ?? "") { if let p, p.isComic { await ComicStory.shared.load(p) } }
        .accessibilityHidden(true)
    }

    @ViewBuilder private func image(_ p: WordPictures.Picture) -> some View {
        if p.isComic, let key = ComicStory.shared.panels(p)?[safe: ComicStory.keyPanel(captions: p.captions, headword: headword)] {
            Image(uiImage: key).resizable().scaledToFill()
        } else {
            WordPictureImage(picture: p, contentMode: .fill)
        }
    }
}
