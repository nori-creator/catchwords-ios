import SwiftUI

/// 話で見る — a 4コマ one panel at a time, large (the C of https://claude.ai/artifact/8p6WCFmdmuvEc3EntuXSb6, owner
/// 2026-12-07 「はい　全てその通りですすめて」): the panel across the width (corner 28, 「n / 4」 on it), its caption under it
/// at 32 with the reading of every character (設定 › 発音表記, the proportions of `SentenceRuby`), the caption's meaning
/// at 15, and the four panels small under that (where you are; tap one to go there). A tap on the panel goes to the next
/// one; after the fourth, `onEnd`. The panel changes in place, crossfaded — never slid sideways (2026-10-30: sliding tires
/// the eyes). Each caption is heard as its panel comes; with `auto` the next panel comes 0.6 s after the voice ends.
struct WordStoryView: View {
    let picture: WordPictures.Picture
    let headword: String
    @Binding var current: Int
    var auto: Bool = false
    var onEnd: () -> Void = {}

    @State private var seen = 0
    @State private var readings = GrammarReadings()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private let story = ComicStory.shared

    /// The picture as it is now (its translations may come after it).
    private var live: WordPictures.Picture { WordPictures.shared.picture(headword) ?? picture }
    private var captions: [String] { Array(live.captions.prefix(4)) }

    var body: some View {
        let panels = story.panels(live)
        VStack(spacing: 0) {
            big(panels)
            ZStack {
                caption
                    .id(current)
                    .transition(reduceMotion ? .opacity : .opacity.combined(with: .offset(y: 4)))
            }
            .animation(.easeOut(duration: 0.25), value: current)
            thumbs(panels)
                .padding(.top, 16)
        }
        .task(id: live.path ?? live.url) {
            await story.load(live)
            await readings.load(captions)
            await WordPictures.shared.loadGlosses(headword)
        }
        .task(id: "\(current)-\(auto)") { await heard() }
        .onChange(of: current) { _, now in seen = max(seen, now) }
        .onDisappear { SoundService.shared.stopSpeaking() }
    }

    // MARK: The panel

    private func big(_ panels: [UIImage]?) -> some View {
        Theme.surface2
            .aspectRatio(1, contentMode: .fit)
            .overlay {
                if let panels {
                    ZStack {
                        ForEach(panels.indices, id: \.self) { i in
                            Image(uiImage: panels[i])
                                .resizable()
                                .scaledToFill()
                                .opacity(i == current ? 1 : 0)
                        }
                    }
                    .animation(.easeInOut(duration: reduceMotion ? 0.2 : 0.32), value: current)
                } else {
                    ProgressView().tint(Theme.muted)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
            .overlay(alignment: .topLeading) {
                Text(verbatim: "\(current + 1) / 4")
                    .font(.system(size: 13, weight: .bold).monospacedDigit())
                    .foregroundStyle(.white)
                    .padding(.horizontal, 10)
                    .frame(height: 26)
                    .background(.black.opacity(0.45), in: Capsule())
                    .padding(12)
                    .accessibilityHidden(true)
            }
            .overlay(alignment: .bottomTrailing) {
                Button {
                    if let c = captions[safe: current] { SoundService.shared.speak(c) }
                } label: {
                    Image(systemName: "speaker.wave.2.fill")
                        .font(.system(size: 14, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(width: 36, height: 36)
                        .background(.black.opacity(0.45), in: Circle())
                        .frame(width: 44, height: 44)
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .padding(6)
                .accessibilityLabel(L("発音を聞く"))
                .accessibilityIdentifier("story.speak")
            }
            .shadow(color: .black.opacity(0.08), radius: 14, y: 6)
            .contentShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
            .onTapGesture { step() }
            .accessibilityElement(children: .contain)
            .accessibilityAddTraits(.isButton)
            .accessibilityLabel(L("次のコマ"))
            .accessibilityIdentifier("story.panel")
    }

    // MARK: The caption and its meaning

    private var caption: some View {
        let text = captions[safe: current] ?? ""
        let gloss = live.glosses?[safe: current] ?? ""
        return VStack(spacing: 4) {
            PatternSentence(text: text, units: readings(text), size: 32, marks: ComicStory.headwordParts(headword))
                .frame(maxWidth: .infinity, minHeight: 53)
            // Read in 繁體中文, the caption is its own meaning.
            if L10n.lang != "zh-TW" {
                Text(verbatim: gloss.isEmpty ? " " : gloss)  // lang-ok: the server's translation for the reader's language
                    .scaledFont(size: 15)
                    .foregroundStyle(Theme.muted)
                    .multilineTextAlignment(.center)
                    .lineSpacing(2)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity)
            }
        }
        .padding(.top, 12)
        .accessibilityIdentifier("story.caption")
    }

    // MARK: Where you are

    private func thumbs(_ panels: [UIImage]?) -> some View {
        HStack(spacing: 8) {
            ForEach(0..<4, id: \.self) { j in
                Button {
                    SoundService.shared.stopSpeaking()
                    Haptics.selection()
                    current = j
                } label: {
                    Theme.surface2
                        .aspectRatio(4.0 / 3.0, contentMode: .fit)
                        .overlay {
                            if let img = panels?[safe: j] {
                                Image(uiImage: img).resizable().scaledToFill()
                            }
                        }
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .overlay {
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .strokeBorder(Theme.primary, lineWidth: j == current ? 3 : 0)
                        }
                        .overlay(alignment: .topLeading) {
                            Text(verbatim: "\(j + 1)")
                                .font(.system(size: 11, weight: .bold).monospacedDigit())
                                .foregroundStyle(.white)
                                .frame(width: 18, height: 18)
                                .background(.black.opacity(0.45), in: Circle())
                                .padding(5)
                        }
                        .opacity(j == current || j <= seen ? 1 : 0.5)
                        .animation(.easeInOut(duration: 0.2), value: current)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(L("\(j + 1)コマ目"))
                .accessibilityIdentifier("story.thumb.\(j)")
            }
        }
    }

    // MARK: Moving

    /// The next panel, or the end after the fourth.
    private func step() {
        SoundService.shared.stopSpeaking()
        if current < 3 {
            Haptics.selection()
            current += 1
        } else {
            onEnd()
        }
    }

    /// The panel's caption, heard; with 自動 the next panel 0.6 s after it.
    private func heard() async {
        guard let text = captions[safe: current], !text.isEmpty else { return }
        try? await Task.sleep(for: .milliseconds(reduceMotion ? 120 : 280))
        guard !Task.isCancelled else { return }
        if auto {
            await SoundService.shared.speakAndWait(text)
            try? await Task.sleep(for: .milliseconds(600))
            guard !Task.isCancelled, auto else { return }
            step()
        } else {
            SoundService.shared.speak(text)
        }
    }
}

/// 話で見る from the word page (the 4コマ under it is shown whole, without captions): the same story in a sheet, with
/// 「次へ」 at the foot and 「閉じる」 after the fourth panel.
struct WordStorySheet: View {
    let picture: WordPictures.Picture
    let headword: String
    @Environment(\.dismiss) private var dismiss
    @State private var current: Int

    /// `start`: the panel it opens on (the UI previews show the third).
    init(picture: WordPictures.Picture, headword: String, start: Int = 0) {
        self.picture = picture
        self.headword = headword
        _current = State(initialValue: min(3, max(0, start)))
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Text(L("話で見る"))
                    .scaledFont(size: 13, weight: .bold)
                    .foregroundStyle(Theme.muted)
                Text(verbatim: headword)
                    .scaledFont(size: 15, weight: .bold)
                    .foregroundStyle(Theme.foreground)
                    .taiwanGlyphs()
                Spacer()
                Button {
                    SoundService.shared.stopSpeaking()
                    dismiss()
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(Theme.muted)
                        .frame(width: 32, height: 32)
                        .background(Circle().fill(Theme.surface2))
                }
                .buttonStyle(.plain)
                .accessibilityLabel(L("閉じる"))
                .accessibilityIdentifier("story.close")
            }
            .padding(.horizontal, 16)
            .padding(.top, 18)
            ScrollView {
                WordStoryView(picture: picture, headword: headword, current: $current) { dismiss() }
                    .padding(.horizontal, 16)
                    .padding(.top, 14)
                    .padding(.bottom, 24)
                    .frame(maxWidth: 640)
                    .frame(maxWidth: .infinity)
            }
            .scrollIndicators(.hidden)
            .scrollBounceBehavior(.basedOnSize)
            Button {
                if current < 3 {
                    SoundService.shared.stopSpeaking()
                    Haptics.selection()
                    current += 1
                } else {
                    dismiss()
                }
            } label: {
                HStack(spacing: 8) {
                    Text(current < 3 ? L("次へ") : L("閉じる"))
                    if current < 3 { Image(systemName: "arrow.right") }
                }
                .scaledFont(size: 17, weight: .bold)
                .foregroundStyle(.white)
                .frame(maxWidth: 560, minHeight: 54)
                .background(Capsule().fill(Theme.primary))
                .frame(maxWidth: .infinity)
            }
            .buttonStyle(.plain)
            .padding(.horizontal, 16)
            .padding(.top, 8)
            .padding(.bottom, 12)
            .accessibilityIdentifier("story.next")
        }
        .background(Theme.background.ignoresSafeArea())
        .presentationDetents([.large])
        .presentationDragIndicator(.visible)
    }
}
