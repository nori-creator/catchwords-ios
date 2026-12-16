import SwiftUI

/// 予習・じっくり (owner 2026-12-05〜06): one word at a time, a few pages sent sideways like stories — 意味 → (話で見る:
/// a word with a 4コマ, its story one panel at a time, owner 2026-12-07) → ニュアンス
/// (with the scenes it is said in) → 型 (the formula over a model sentence, and the pattern drill: わかる → まねる → 型で言う)
/// → 似た語 (the conclusion first: 「似た単語との区別は結論を一番上に」) → 小テスト (every sentence at once, checked together at
/// the end: 「すべての例文を一度に表示してすべて回答し終わった後に最後に答え合わせ」, similar words only). A word without
/// similar words ends after its pattern. No 由来 here (owner 2026-12-05: 「由来やなぜこの意味になるのかは要らない」), no
/// Chinese definition (「中国語の意味いらない」). 自動 sends the pages on by themselves (「自動スライドモードon offつけて」); it
/// stops at the quiz.
struct PreviewDeepView: View {
    let title: String
    let words: [StudyWord]
    @Environment(\.dismiss) private var dismiss
    @State private var index = 0
    @State private var page = 0
    @State private var finished = false
    @State private var drill: PatternDrill?
    @State private var readings = GrammarReadings()
    /// The quiz's picks (sentence → word) and whether it has been checked.
    @State private var picks: [Int: String] = [:]
    @State private var checked = false
    @State private var autoTick: Task<Void, Never>?
    @State private var autoStart = Date()
    /// The 4コマ's panel on 話で見る.
    @State private var storyPanel = 0
    @AppStorage("study.deep.auto") private var auto = false
    private let packs = StudyPacks.shared

    /// `start`: the first word not through 予習・じっくり yet (`StudyProgress.firstUndone`).
    init(title: String, words: [StudyWord], start: Int = 0) {
        self.title = title
        self.words = words
        _index = State(initialValue: words.indices.contains(start) ? start : 0)
    }

    enum Page: Hashable { case meaning, story, nuance, pattern, contrast, quiz }

    private var word: StudyWord? { words.indices.contains(index) ? words[index] : nil }

    private func pages(_ w: StudyWord) -> [Page] {
        var out: [Page] = [.meaning]
        if WordPictures.shared.picture(w.headword)?.isComic == true { out.append(.story) }
        if w.nuance != nil || !(w.extras?.usageScenes ?? []).isEmpty { out.append(.nuance) }
        if w.chunk != nil { out.append(.pattern) }
        let pack = packs.pack(w.id)
        if !w.contrasts.isEmpty || !(pack?.contrast?.conclusion.isEmpty ?? true) { out.append(.contrast) }
        if !(pack?.contrast?.quiz.isEmpty ?? true) { out.append(.quiz) }
        return out
    }

    var body: some View {
        ZStack {
            Theme.background.ignoresSafeArea()
            if finished || word == nil {
                end
            } else if let w = word {
                let list = pages(w)
                let current = list[min(page, list.count - 1)]
                VStack(spacing: 0) {
                    bar(w, pages: list)
                    ScrollView {
                        content(current, w)
                            .padding(.horizontal, 16)
                            .padding(.top, 14)
                            .padding(.bottom, 24)
                            .frame(maxWidth: 640)
                            .frame(maxWidth: .infinity)
                    }
                    .scrollIndicators(.hidden)
                    .scrollBounceBehavior(.basedOnSize)
                    .id(w.id + "\(page)")
                    .transition(.asymmetric(insertion: .move(edge: .trailing).combined(with: .opacity),
                                            removal: .opacity))
                    foot(current, last: page >= list.count - 1)
                }
                .contentShape(Rectangle())
                .simultaneousGesture(DragGesture(minimumDistance: 30).onEnded { v in
                    guard abs(v.translation.width) > abs(v.translation.height) * 1.5 else { return }
                    if v.translation.width < 0 { forward() } else { back() }
                })
            }
        }
        .task(id: index) { await prepare() }
        .task(id: "\(index)-\(page)-\(auto)") { await runAuto() }
        .fullScreenCover(item: $drill) { d in
            PatternDrillView(drill: d) { _, _ in
                Task {
                    try? await Task.sleep(for: .milliseconds(350))
                    forward()
                }
            }
        }
        .onDisappear {
            autoTick?.cancel()
            SoundService.shared.stopSpeaking()
        }
    }

    // MARK: The bar: close, the word's pages, which word, 自動

    private func bar(_ w: StudyWord, pages list: [Page]) -> some View {
        VStack(spacing: 10) {
            HStack(spacing: 5) {
                ForEach(list.indices, id: \.self) { i in
                    GeometryReader { g in
                        ZStack(alignment: .leading) {
                            Capsule().fill(Theme.border)
                            Capsule().fill(Theme.primary)
                                .frame(width: g.size.width * fill(i))
                        }
                    }
                    .frame(height: 4)
                }
            }
            HStack(spacing: 10) {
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
                .accessibilityIdentifier("previewdeep.close")
                Text(verbatim: w.headword)
                    .scaledFont(size: 15, weight: .bold)
                    .foregroundStyle(Theme.foreground)
                    .taiwanGlyphs()
                Text(verbatim: "\(index + 1) / \(words.count)")
                    .scaledFont(size: 13, weight: .semibold, monospacedDigit: true)
                    .foregroundStyle(Theme.muted)
                Spacer()
                Button {
                    auto.toggle()
                    Haptics.selection()
                } label: {
                    Label(L("自動"), systemImage: auto ? "pause.fill" : "play.fill")
                        .scaledFont(size: 13, weight: .bold)
                        .foregroundStyle(auto ? .white : Theme.primaryInk)
                        .padding(.horizontal, 12)
                        .frame(height: 32)
                        .background(Capsule().fill(auto ? Theme.primary : Theme.inset))
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("previewdeep.auto")
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 8)
    }

    /// A segment's fill: done pages full, the page on screen filling with 自動 (else full at once).
    private func fill(_ i: Int) -> CGFloat {
        if i < page { return 1 }
        if i > page { return 0 }
        return 1
    }

    // MARK: Pages

    @ViewBuilder
    private func content(_ p: Page, _ w: StudyWord) -> some View {
        switch p {
        case .meaning: meaningPage(w)
        case .story: storyPage(w)
        case .nuance: nuancePage(w)
        case .pattern: patternPage(w)
        case .contrast: contrastPage(w)
        case .quiz: quizPage(w)
        }
    }

    private func label(_ text: String, _ icon: String) -> some View {
        Label(text, systemImage: icon)
            .scaledFont(size: 13, weight: .bold)
            .foregroundStyle(Theme.muted)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func meaningPage(_ w: StudyWord) -> some View {
        VStack(spacing: 18) {
            Group {
                if let p = WordPictures.shared.picture(w.headword) {
                    Theme.surface2
                        .aspectRatio(WordPictureThumb.aspect(p), contentMode: .fit)
                        .overlay {
                            // A 4コマ: the panel the word turns the story in (the whole story is the next page).
                            if p.isComic, let key = ComicStory.shared.panels(p)?[safe: ComicStory.keyPanel(captions: p.captions, headword: w.headword)] {
                                Image(uiImage: key).resizable().scaledToFill()
                            } else {
                                WordPictureImage(picture: p, contentMode: .fill)
                            }
                        }
                        .frame(maxHeight: 300)
                        .task(id: p.path ?? p.url) { if p.isComic { await ComicStory.shared.load(p) } }
                } else {
                    WordGlyphCard(headword: w.headword)
                        .frame(maxHeight: 240)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
            .shadow(color: .black.opacity(0.08), radius: 14, y: 6)
            VStack(spacing: 10) {
                WordTagsRow(partOfSpeech: w.partOfSpeech, register: w.register)
                    .fixedSize()
                HStack(alignment: .center, spacing: 14) {
                    ZhuyinWordView(headword: w.headword, zhuyin: w.zhuyin, size: 52, weight: .bold, pinyin: w.pinyin,
                                   language: "zh-TW")
                    SpeakerButton(text: w.headword, size: 44)
                }
                Text(w.meaning)  // lang-ok: ReaderLanguage.shown in StudyWord.make
                    .scaledFont(size: 28, weight: .heavy)
                    .foregroundStyle(Theme.foreground)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("previewdeep.meaning")
            }
        }
    }

    /// 話で見る: the 4コマ one panel at a time (`WordStoryView`). 「次へ」 and a tap on the panel go through the panels,
    /// then to the next page; 自動 hears each caption and goes on 0.6 s after it.
    @ViewBuilder
    private func storyPage(_ w: StudyWord) -> some View {
        if let p = WordPictures.shared.picture(w.headword) {
            VStack(alignment: .leading, spacing: 12) {
                label(L("話で見る"), "book.pages")
                WordStoryView(picture: p, headword: w.headword, current: $storyPanel, auto: auto) { forward() }
            }
        }
    }

    private func nuancePage(_ w: StudyWord) -> some View {
        VStack(alignment: .leading, spacing: 22) {
            if let n = w.nuance {
                VStack(alignment: .leading, spacing: 12) {
                    label(L("ニュアンス"), "scope")
                    markedText(ReaderLanguage.shown(n), size: 24, weight: .semibold)
                        .lineSpacing(6)
                        .fixedSize(horizontal: false, vertical: true)
                    if let r = w.register {
                        Text(r == "written" ? L("書き言葉") : L("話し言葉"))
                            .scaledFont(size: 13, weight: .semibold)
                            .foregroundStyle(Theme.foreground.opacity(0.75))
                            .padding(.horizontal, 10)
                            .padding(.vertical, 4)
                            .background(Theme.secondary, in: Capsule())
                    }
                }
                .padding(20)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 28, style: .continuous).fill(Theme.card))
                .shadow(color: .black.opacity(0.05), radius: 10, y: 3)
            }
            let scenes = (w.extras?.usageScenes ?? []).map { ReaderLanguage.shown($0) }.filter { !$0.isEmpty }
            if !scenes.isEmpty {
                VStack(alignment: .leading, spacing: 12) {
                    label(L("使う場面"), "bubble.left.and.bubble.right")
                    ForEach(Array(scenes.prefix(3).enumerated()), id: \.offset) { i, s in
                        HStack(alignment: .firstTextBaseline, spacing: 12) {
                            Text(verbatim: "\(i + 1)")
                                .font(.system(size: 13, weight: .bold).monospacedDigit())
                                .foregroundStyle(Theme.primaryInk)
                                .frame(width: 26, height: 26)
                                .background(Circle().fill(Theme.inset))
                            markedText(s, size: 17, weight: .medium)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
            }
        }
    }

    private func patternPage(_ w: StudyWord) -> some View {
        let pack = packs.pack(w.id)
        let chunks = Array((w.formulaChunks.isEmpty ? [w.chunk].compactMap { $0 } : w.formulaChunks).prefix(2))
        return VStack(alignment: .leading, spacing: 14) {
            label(L("よく使う形"), "square.grid.2x2")
            ForEach(Array(chunks.enumerated()), id: \.offset) { _, c in
                patternCard(w, chunk: c, pack: pack)
            }
        }
    }

    private func patternCard(_ w: StudyWord, chunk c: UsageChunk, pack: StudyPack?) -> some View {
        let model = WordDrill.sentences(w, chunk: c, pack: pack).first
        let drill = WordDrill.make(w, chunk: c, pack: pack)
        let marks = WordDrill.keys(c).filter { $0.contains(c.headForm(w.headword)) || c.headForm(w.headword).contains($0) }
        return VStack(alignment: .leading, spacing: 14) {
            if c.formula != nil {
                FormulaBlocks(parts: WordDrill.formula(c, headword: w.headword), size: 21, centered: false)
            } else {
                Text(verbatim: c.text)
                    .scaledFont(size: 24, weight: .bold)
                    .foregroundStyle(Theme.primaryInk)
                    .taiwanGlyphs()
            }
            if let model {
                HStack(alignment: .center, spacing: 10) {
                    PatternSentence(text: model.zh, units: readings(model.zh), size: 24, marks: marks)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    SpeakerButton(text: model.zh, size: 40)
                }
                if !model.ja.isEmpty {
                    Text(ReaderLanguage.shown(model.ja))
                        .scaledFont(size: 15)
                        .foregroundStyle(Theme.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            if let drill {
                Button {
                    autoTick?.cancel()
                    SoundService.shared.pon(open: true)
                    self.drill = drill
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "mic.fill")
                        Text(L("型で言ってみる"))
                        Spacer(minLength: 4)
                        Text(L("約\(max(1, drill.turns.filter(\.speaks).count * 5))秒"))
                            .scaledFont(size: 13, weight: .semibold)
                            .opacity(0.8)
                    }
                    .scaledFont(size: 16, weight: .bold)
                    .foregroundStyle(.white)
                    .padding(.horizontal, 18)
                    .frame(minHeight: 50)
                    .background(Capsule().fill(Theme.primary))
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("previewdeep.drill")
            }
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 28, style: .continuous).fill(Theme.card))
        .shadow(color: .black.opacity(0.05), radius: 10, y: 3)
    }

    /// The conclusion first (which word in which situation), then each word with its line.
    private func contrastPage(_ w: StudyWord) -> some View {
        let lines = packs.pack(w.id)?.contrast?.conclusion ?? []
        let rows = Self.contrastRows(w)
        return VStack(alignment: .leading, spacing: 16) {
            label(L("似た語との違い"), "arrow.triangle.branch")
            if !lines.isEmpty {
                VStack(alignment: .leading, spacing: 0) {
                    Text(L("結論"))
                        .scaledFont(size: 12, weight: .bold)
                        .foregroundStyle(Theme.primaryInk)
                        .padding(.bottom, 10)
                    ForEach(Array(lines.enumerated()), id: \.offset) { i, line in
                        if i > 0 { Divider().padding(.vertical, 10) }
                        HStack(alignment: .center, spacing: 12) {
                            markedText(ReaderLanguage.shown(line.when), size: 16, weight: .medium)
                                .fixedSize(horizontal: false, vertical: true)
                                .frame(maxWidth: .infinity, alignment: .leading)
                            Image(systemName: "arrow.right")
                                .font(.system(size: 13, weight: .bold))
                                .foregroundStyle(StudyColor.plus)
                            wordChip(line.word, isSelf: line.word == w.headword)
                        }
                    }
                }
                .padding(18)
                .background(RoundedRectangle(cornerRadius: 24, style: .continuous).fill(Theme.card))
                .shadow(color: .black.opacity(0.05), radius: 10, y: 3)
            }
            VStack(spacing: 10) {
                ForEach(rows, id: \.word) { c in
                    HStack(alignment: .top, spacing: 12) {
                        VStack(alignment: .leading, spacing: 4) {
                            wordChip(c.word, isSelf: c.isSelf || c.word == w.headword)
                            if !c.gloss.isEmpty {
                                Text(ReaderLanguage.shown(c.gloss))
                                    .scaledFont(size: 12.5, weight: .semibold)
                                    .foregroundStyle(Theme.muted)
                                    .lineLimit(2)
                            }
                        }
                        .frame(width: 104, alignment: .leading)
                        markedText(ReaderLanguage.shown(c.note), size: 15)
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        SpeakerButton(text: c.word, size: 34)
                    }
                    .padding(14)
                    .background(RoundedRectangle(cornerRadius: 20, style: .continuous)
                        .fill(c.isSelf || c.word == w.headword ? Theme.inset : Theme.card))
                }
            }
        }
    }

    /// The headword first, then the words it is mixed up with.
    static func contrastRows(_ w: StudyWord) -> [WordContrast] {
        let mine = w.contrasts.filter { $0.isSelf || $0.word == w.headword }
        let others = w.contrasts.filter { !($0.isSelf || $0.word == w.headword) }
        return Array((mine.prefix(1) + others).prefix(4))
    }

    private func wordChip(_ text: String, isSelf: Bool) -> some View {
        Text(verbatim: text)
            .scaledFont(size: 18, weight: .bold)
            .foregroundStyle(isSelf ? .white : Theme.primaryInk)
            .padding(.horizontal, 12)
            .padding(.vertical, 5)
            .background(Capsule().fill(isSelf ? Theme.primary : Theme.inset))
            .fixedSize()
            .taiwanGlyphs()
    }

    /// Every sentence at once; the words picked under each; checked together.
    private func quizPage(_ w: StudyWord) -> some View {
        let quiz = Array((packs.pack(w.id)?.contrast?.quiz ?? []).prefix(5))
        return VStack(alignment: .leading, spacing: 14) {
            label(L("小テスト・使い分け"), "checklist")
            Text(L("空いている所に入る語を選んで、最後に答え合わせ"))
                .scaledFont(size: 14)
                .foregroundStyle(Theme.muted)
            ForEach(Array(quiz.enumerated()), id: \.offset) { i, q in
                quizRow(i, q)
            }
        }
    }

    private func quizRow(_ i: Int, _ q: StudyPack.Contrast.Blank) -> some View {
        let (before, after) = q.halves
        let pick = picks[i]
        let right = checked && pick == q.answer
        let wrong = checked && pick != q.answer
        return VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text(verbatim: "\(i + 1)")
                    .font(.system(size: 13, weight: .bold).monospacedDigit())
                    .foregroundStyle(Theme.muted)
                (Text(verbatim: before)
                    + Text(verbatim: " \(checked ? q.answer : (pick ?? "＿＿")) ")
                        .foregroundColor(checked ? Theme.ok : (pick == nil ? Theme.muted : Theme.primaryInk))
                        .bold()
                        .underline()
                    + Text(verbatim: after))
                    .scaledFont(size: 21, weight: .medium)
                    .foregroundStyle(Theme.foreground)
                    .fixedSize(horizontal: false, vertical: true)
                    .taiwanGlyphs()
            }
            HStack(spacing: 8) {
                ForEach(q.options, id: \.self) { o in
                    Button {
                        guard !checked else { return }
                        Haptics.selection()
                        picks[i] = o
                    } label: {
                        Text(verbatim: o)
                            .scaledFont(size: 17, weight: .bold)
                            .foregroundStyle(chipInk(o, q: q, pick: pick))
                            .padding(.horizontal, 16)
                            .frame(minHeight: 40)
                            .background(Capsule().fill(chipFill(o, q: q, pick: pick)))
                            .taiwanGlyphs()
                    }
                    .buttonStyle(.plain)
                }
                Spacer(minLength: 0)
                SpeakerButton(text: q.filled, size: 34)
                    .opacity(checked ? 1 : 0)
            }
            if checked {
                VStack(alignment: .leading, spacing: 4) {
                    if !q.ja.isEmpty {
                        Text(ReaderLanguage.shown(q.ja))
                            .scaledFont(size: 14)
                            .foregroundStyle(Theme.muted)
                    }
                    if !q.why.isEmpty {
                        markedText(ReaderLanguage.shown(q.why), size: 14.5, weight: .medium)
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
                .transition(.opacity)
            }
        }
        .padding(16)
        .background(RoundedRectangle(cornerRadius: 22, style: .continuous)
            .fill(right ? StudyColor.okBg : wrong ? StudyColor.ngBg : Theme.card))
    }

    private func chipFill(_ o: String, q: StudyPack.Contrast.Blank, pick: String?) -> Color {
        if checked {
            if o == q.answer { return Theme.ok }
            if o == pick { return Theme.destructive.opacity(0.85) }
            return Theme.surface2
        }
        return o == pick ? Theme.primary : Theme.surface2
    }

    private func chipInk(_ o: String, q: StudyPack.Contrast.Blank, pick: String?) -> Color {
        if checked { return o == q.answer || o == pick ? .white : Theme.muted }
        return o == pick ? .white : Theme.foreground
    }

    // MARK: The foot

    private func foot(_ p: Page, last: Bool) -> some View {
        Group {
            if p == .quiz, let w = word {
                let quiz = Array((packs.pack(w.id)?.contrast?.quiz ?? []).prefix(5))
                if checked {
                    mainButton(L("次の語へ"), icon: "arrow.right") { nextWord() }
                } else {
                    mainButton(L("答え合わせ"), icon: "checkmark") {
                        let rightCount = quiz.indices.filter { picks[$0] == quiz[$0].answer }.count
                        withAnimation(.easeInOut(duration: 0.3)) { checked = true }
                        if rightCount == quiz.count {
                            SoundService.shared.play(.c6Choose, volume: 0.55)
                            Haptics.success()
                        } else {
                            Haptics.warning()
                        }
                    }
                    .disabled(picks.count < quiz.count)
                    .opacity(picks.count < quiz.count ? 0.45 : 1)
                }
            } else if p == .story, storyPanel < 3 {
                mainButton(L("次へ"), icon: "arrow.right") {
                    SoundService.shared.stopSpeaking()
                    Haptics.selection()
                    storyPanel += 1
                }
            } else {
                mainButton(last ? L("次の語へ") : L("次へ"), icon: "arrow.right") { forward() }
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 8)
        .padding(.bottom, 12)
    }

    private func mainButton(_ title: String, icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Text(title)
                Image(systemName: icon)
            }
            .scaledFont(size: 17, weight: .bold)
            .foregroundStyle(.white)
            .frame(maxWidth: 560, minHeight: 54)
            .background(Capsule().fill(Theme.primary))
            .frame(maxWidth: .infinity)
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("previewdeep.next")
    }

    // MARK: Moving

    private func forward() {
        guard let w = word else { return }
        let list = pages(w)
        if page + 1 < list.count {
            if list[page + 1] == .quiz { picks = [:]; checked = false }
            if list[page + 1] == .story { storyPanel = 0 }
            withAnimation(.easeOut(duration: 0.28)) { page += 1 }
            Haptics.selection()
        } else {
            nextWord()
        }
    }

    private func back() {
        guard page > 0 else { return }
        storyPanel = 0
        withAnimation(.easeOut(duration: 0.28)) { page -= 1 }
    }

    private func nextWord() {
        if let w = word { StudyProgress.markDeep(w.id) }
        picks = [:]
        checked = false
        storyPanel = 0
        if index + 1 < words.count {
            SoundService.shared.play(.c6StagePad, volume: 0.4)
            withAnimation(.easeOut(duration: 0.28)) {
                page = 0
                index += 1
            }
        } else {
            SoundService.shared.play(.c6CatchJingle, volume: 0.6)
            withAnimation(.easeInOut(duration: 0.4)) { finished = true }
        }
    }

    /// The word's pack and readings; its sound on the meaning page.
    private func prepare() async {
        guard let w = word else { return }
        let near = words[index..<min(words.count, index + 3)].map(\.id)
        async let packsRead: Void = packs.load(near)
        let nearWords = words[index..<min(words.count, index + 3)].map(\.headword)
        async let picturesRead: Void = WordPictures.shared.load(nearWords)
        SoundService.shared.speak(w.headword)
        let sentences = (w.formulaChunks.isEmpty ? [w.chunk].compactMap { $0 } : w.formulaChunks).prefix(2)
            .compactMap { WordDrill.sentences(w, chunk: $0, pack: packs.pack(w.id)).first?.zh }
        await readings.load(sentences)
        await packsRead
        let more = (w.formulaChunks.prefix(2)).compactMap { WordDrill.sentences(w, chunk: $0, pack: packs.pack(w.id)).first?.zh }
        await readings.load(more)
        await picturesRead
    }

    /// 自動: the meaning 5 s, the nuance 8 s, the pattern (its model heard) 10 s, the similar words 12 s; never the quiz.
    private func runAuto() async {
        autoTick?.cancel()
        guard auto, !finished, let w = word else { return }
        let list = pages(w)
        let p = list[min(page, list.count - 1)]
        let seconds: Double
        switch p {
        case .meaning: seconds = 5
        case .story: return  // its panels go on by themselves (`WordStoryView`), then to the next page
        case .nuance: seconds = 8
        case .pattern:
            seconds = 10
            if let c = w.formulaChunks.first ?? w.chunk,
               let s = WordDrill.sentences(w, chunk: c, pack: packs.pack(w.id)).first {
                try? await Task.sleep(for: .milliseconds(500))
                SoundService.shared.speak(s.zh)
            }
        case .contrast: seconds = 12
        case .quiz: return
        }
        try? await Task.sleep(for: .seconds(seconds))
        guard !Task.isCancelled, auto, drill == nil else { return }
        forward()
    }

    // MARK: The end

    private var end: some View {
        VStack(spacing: 16) {
            Spacer()
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 56, weight: .semibold))
                .foregroundStyle(Theme.ok)
            Text(L("予習が終わりました"))
                .scaledFont(size: 26, weight: .heavy)
                .foregroundStyle(Theme.foreground)
            Text(L("\(words.count)語を予習しました。"))
                .scaledFont(size: 16)
                .foregroundStyle(Theme.muted)
            Spacer()
            VStack(spacing: 10) {
                mainButton(L("最初からもう一度"), icon: "arrow.counterclockwise") {
                    index = 0
                    page = 0
                    finished = false
                }
                Button { dismiss() } label: {
                    Text(L("閉じる"))
                        .scaledFont(size: 16, weight: .semibold)
                        .foregroundStyle(Theme.primaryInk)
                        .frame(maxWidth: .infinity, minHeight: 48)
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 20)
        }
    }
}

/// Which words have been through 予習・じっくり (this phone, per account): the mode starts at the first word not done.
enum StudyProgress {
    private static var key: String { "study.deep.done.\(SupabaseClient.shared.userId ?? "-")" }

    static func deepDone() -> Set<String> { Set(UserDefaults.standard.stringArray(forKey: key) ?? []) }

    static func markDeep(_ id: String) {
        var s = deepDone()
        guard s.insert(id).inserted else { return }
        UserDefaults.standard.set(Array(s), forKey: key)
    }

    /// The first word not done yet (0 when every word has been).
    static func firstUndone(_ words: [StudyWord]) -> Int {
        let done = deepDone()
        return words.firstIndex { !done.contains($0.id) } ?? 0
    }
}
