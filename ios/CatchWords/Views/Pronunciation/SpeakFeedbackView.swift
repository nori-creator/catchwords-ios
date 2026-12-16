import SwiftUI

/// The result of one spoken try (復習・予習で言う, 毎日の発音練習), in the look the owner chose on 2026-12-08 (第6版,
/// 「おけこれですすむて」 — https://claude.ai/artifact/FwtmuSVT7sDFqtekgnChDJ), in this order:
/// 1. the score — the app's blue, the score on the left with its tier, the white hexagon of this try's elements on the
///    right with how each moved since the last try (the middle left empty), and one line: understood, 前回 → 今回;
/// 2. each syllable's score (声調・子音・長さ);
/// 3. the chart (`WordPitchChart`): the natives' range and the learner's line on real time, ✓ or what is off over each
///    syllable, and the line to aim for with one note — as long as the natives and ending at their height;
///    listening: 手本・あなた・交互に, 音節ごとに・ゆっくり・自分の声で正しく;
/// 4. what to fix (`SpeakFix`): one line of what and one of how each, the model's voice beside it.
/// One blue for every mark, nothing glows or moves, nothing opens from below (owner 12-08: 「赤とかいろんな色混ぜなくて
/// いいし、光らせなくてもいい…詳しい分析が下から出るようにしなくていい…情報が多すぎる」).
struct SpeakFeedbackView: View {
    let verdict: SpeakVerdict
    let word: WordTones
    let band: ProsodyBand?
    var source: ReferenceSource? = nil
    /// The learner's try (16 kHz mono), only in memory.
    let samples: [Float]
    var golden: [Float]? = nil
    /// The score and the elements of the try before (「前回 68 → 75」, ▲ / ▼ on the hexagon). Without them, the last try
    /// of the word kept on this phone.
    var previous: Int? = nil
    var previousElements: [PronunciationSkill: Int]? = nil
    let player: LabPlayer
    /// A page of its own (a sheet): the blue reaches the top with 閉じる and the word. nil: inside another screen, the blue
    /// is a card.
    var page: Page? = nil
    /// The page's scroll view, to bring a fix into view from its number on the chart.
    var scroll: ScrollViewProxy? = nil

    struct Page {
        /// 「3 / 8」 in a session.
        var count: String? = nil
        var onClose: () -> Void
    }

    /// The try before this one: its score and elements.
    struct Before: Equatable {
        var score: Int?
        var elements: [PronunciationSkill: Int]?
    }

    /// The syllable the pass line heard in another tone (`SpeakGate.check`), read once when the result opens.
    @State private var slip: ToneSlip?
    @State private var before: Before?
    /// The model in the learner's range (`ToneVariants.inRange`), made the first time it is asked for.
    @State private var ownRangeModel: [Float]?
    /// Moved into the learner's range, the model's tones were no longer clear to the judge (`checkedInRange`).
    @State private var ownRangeUnclear = false
    /// The fix whose number was tapped on the chart (outlined for a moment).
    @State private var flash: Int?

    private var diagnosis: SpeakDiagnosis? { verdict.diagnosis }
    private var surface: [ToneSandhi.Syllable] { ToneSandhi.surface(word) }
    private var fixes: [SpeakFix] { SpeakFix.make(diagnosis?.issues ?? []) }
    private var elements: [PronunciationSkill: Int] { diagnosis?.elements ?? [:] }

    var body: some View {
        Group {
            if let score = verdict.score {
                if page != nil {
                    VStack(spacing: -22) {
                        hero(score)
                        paper(score)
                            .padding(.horizontal, 16)
                            .padding(.top, 2)
                            .padding(.bottom, 32)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(ResultStyle.paper,
                                        in: UnevenRoundedRectangle(topLeadingRadius: 26, topTrailingRadius: 26,
                                                                   style: .continuous))
                            .zIndex(1)
                    }
                } else {
                    VStack(alignment: .leading, spacing: 0) {
                        hero(score)
                            .clipShape(.rect(cornerRadius: 28, style: .continuous))
                        paper(score)
                    }
                }
            }
        }
        .onAppear {
            if slip == nil { slip = SpeakGate.check(verdict, word: word).slip }
            if before == nil {
                before = Self.lastTry(word: word, now: verdict, previous: previous, previousElements: previousElements)
            }
        }
    }

    // MARK: - 1. The score

    private func hero(_ score: ProsodyScore) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            if let page {
                ResultTopBar(title: L("発音の結果"), count: page.count, onClose: page.onClose)
                    .padding(.top, 6)
                wordRow
                    .padding(.horizontal, 20)
                    .padding(.top, 4)
            }
            ResultScoreBlock(cap: L("ネイティブ度"), score: score.total) {
                ResultHexagon(values: elements, previous: before?.elements)
                    .frame(height: 236)
            } meta: {
                metaRow
                    .padding(.trailing, 12)
            }
            .padding(.leading, 20)
            .padding(.trailing, 8)
            .padding(.top, page == nil ? 16 : 4)
            .padding(.bottom, page == nil ? 18 : 38)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(ResultHeroBackground())
        .denseTypeSizeCap()
        .accessibilityIdentifier("speakFeedback.score")
    }

    /// The word, its pinyin, and the model's voice.
    private var wordRow: some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: word.headword)
                    .scaledFont(size: 32, weight: .semibold)
                    .kerning(1.2)
                    .foregroundStyle(.white)
                    .lineLimit(1)
                    .minimumScaleFactor(0.5)
                Text(verbatim: word.syllables.map(\.pinyin).joined(separator: " "))
                    .scaledFont(size: 14)
                    .foregroundStyle(ResultStyle.soft)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
            Button {
                Task { if let model = await Self.modelAudio(word) { player.play(data: model) } }
            } label: {
                Image(systemName: "speaker.wave.2.fill")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 44, height: 44)
                    .background(.white.opacity(0.18), in: Circle())
            }
            .buttonStyle(PressableStyle(scale: 0.9))
            .accessibilityLabel(L("手本を聞く"))
        }
    }

    /// 伝わりました · 前回 68 → 75 · ┅ 前回.
    private var metaRow: some View {
        FlowRow(spacing: 14, alignment: .center) {
            if let heard = heardLine {
                Label(heard.text, systemImage: heard.icon)
            }
            if let then = before?.score, let now = verdict.score?.total {
                Label(L("前回 \(then) → \(now)"),
                      systemImage: now > then ? "arrow.up" : (now < then ? "arrow.down" : "equal"))
            }
            if outlineShown {
                HStack(spacing: 5) {
                    Canvas { ctx, size in
                        var p = Path()
                        p.move(to: CGPoint(x: 1, y: size.height / 2))
                        p.addLine(to: CGPoint(x: size.width - 1, y: size.height / 2))
                        ctx.stroke(p, with: .color(.white), style: StrokeStyle(lineWidth: 1.4, dash: [2.5, 3]))
                    }
                    .frame(width: 16, height: 6)
                    Text(L("前回"))
                }
            }
        }
        .scaledFont(size: 12.5, weight: .semibold)
        .foregroundStyle(.white)
        .labelStyle(.titleAndIcon)
    }

    private var heardLine: (text: String, icon: String)? {
        switch verdict.heard {
        case .word: return (L("伝わりました"), "checkmark.circle.fill")
        case .other where takenBack: return (L("伝わりました"), "checkmark.circle.fill")
        case .other(let text): return (L("「\(text)」に聞こえました"), "questionmark.circle.fill")
        case .unavailable: return nil
        }
    }

    /// The last try's outline is drawn (three corners or more in common).
    private var outlineShown: Bool {
        guard let then = before?.elements else { return false }
        return then.keys.filter { elements[$0] != nil }.count >= 3
    }

    /// Whether the pass line took the word back from the recognition's other candidates (the first text alone did not
    /// pass, and with them the try does).
    private var takenBack: Bool {
        guard !verdict.alternatives.isEmpty else { return false }
        let alone = SpeakGate.decide(heard: verdict.heard, take: verdict.take, word: word, score: verdict.score,
                                     ear: verdict.earTones).reason
        guard alone != .passed else { return false }
        return SpeakGate.decide(heard: verdict.heard, alternatives: verdict.alternatives, take: verdict.take, word: word,
                                score: verdict.score, ear: verdict.earTones).reason == .passed
    }

    /// The try before: the one given, else the word's last try kept on this phone (this one is the newest when it was
    /// kept a moment ago).
    static func lastTry(word: WordTones, now: SpeakVerdict, previous: Int?,
                       previousElements: [PronunciationSkill: Int]?) -> Before {
        if previous != nil || previousElements != nil { return Before(score: previous, elements: previousElements) }
        var list = PronunciationHistory.attempts(word.headword)
        if let last = list.last, let total = now.score?.total, last.score == total,
           Date().timeIntervalSince(last.at) < 600 {
            list.removeLast()
        }
        guard let last = list.last else { return Before(score: nil, elements: nil) }
        let surface = ToneSandhi.surface(word)
        var elements: [PronunciationSkill: Int]?
        if let parts = last.parts, parts.count == surface.count {
            elements = PronunciationSkills.elements(parts: parts, surface: surface)
        }
        return Before(score: last.score, elements: elements)
    }

    // MARK: - The paper

    private func paper(_ score: ProsodyScore) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            ResultSectionTitle(title: L("音節ごとのスコア"))
            syllableTiles(score)
            ResultSectionTitle(title: L("グラフで比べる"))
            chartCard(score)
            fixesSection
            if let slip {
                ToneHeardCard(slip: slip, word: word, player: player)
                    .padding(.top, 16)
            }
            if PronunciationExplain.enabled {
                ExplainTryCard(word: word, verdict: verdict, issues: diagnosis?.issues ?? [], slip: slip)
                    .padding(.top, 16)
            }
        }
    }

    // MARK: - 2. Each syllable

    private struct Bar: Identifiable {
        var name: String
        var value: Int
        var id: String { name }
    }

    private func syllableTiles(_ score: ProsodyScore) -> some View {
        let parts = PronunciationHistory.parts(score, consonants: verdict.consonants, vowels: verdict.vowels)
        let columns = Array(repeating: GridItem(.flexible(), spacing: 10, alignment: .top),
                            count: min(2, max(1, word.syllables.count)))
        return LazyVGrid(columns: columns, alignment: .leading, spacing: 10) {
            ForEach(Array(word.syllables.enumerated()), id: \.offset) { i, s in
                tile(i, s, total: score.syllables[safe: i]?.total, part: parts[safe: i])
            }
        }
    }

    private func tile(_ i: Int, _ s: WordTones.Syllable, total: Int?, part: PronunciationHistory.Part?) -> some View {
        let flagged = fixes.contains { $0.syllable == i }
        var bars: [Bar] = []
        if let part {
            bars.append(Bar(name: L("声調"), value: part.pitch))
            if let c = part.consonant { bars.append(Bar(name: L("子音"), value: c)) }
            if let v = part.vowel { bars.append(Bar(name: L("母音"), value: v)) }
            bars.append(Bar(name: L("長さ"), value: part.length))
        }
        let tone = SpeakText.toneLabel(surface[safe: i], written: s.tone)
        return Button {
            Task { await playPair(i) }
        } label: {
            VStack(alignment: .leading, spacing: 2) {
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    Text(verbatim: s.char)
                        .scaledFont(size: 28, weight: .semibold)
                        .foregroundStyle(Theme.foreground)
                    Spacer(minLength: 4)
                    Text(verbatim: total.map { "\($0)" } ?? "–")
                        .scaledFont(size: 24, weight: .bold, monospacedDigit: true)
                        .foregroundStyle(Theme.foreground)
                }
                Text(verbatim: "\(s.pinyin) · \(tone)")
                    .scaledFont(size: 12)
                    .foregroundStyle(Theme.muted)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.bottom, 6)
                ForEach(bars) { bar in barRow(bar) }
            }
            .padding(.horizontal, 14)
            .padding(.top, 13)
            .padding(.bottom, 12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.card, in: .rect(cornerRadius: 20, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .stroke(ResultStyle.accent, lineWidth: flagged ? 1.5 : 0)
            }
            .shadow(color: Color(hex: 0x102850).opacity(0.04), radius: 1, y: 1)
        }
        .buttonStyle(PressableStyle())
        .accessibilityElement(children: .combine)
        .accessibilityHint(L("押すと、手本 → 自分 の順にその音節だけ聞けます"))
    }

    private func barRow(_ bar: Bar) -> some View {
        HStack(spacing: 7) {
            Text(bar.name)
                .scaledFont(size: 12)
                .foregroundStyle(Theme.foreground.opacity(0.8))
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .frame(width: 44, alignment: .leading)
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(ResultStyle.grid)
                    Capsule().fill(ResultStyle.accent)
                        .frame(width: max(4, geo.size.width * CGFloat(min(max(bar.value, 0), 100)) / 100))
                }
            }
            .frame(height: 5)
            Text(verbatim: "\(bar.value)")
                .scaledFont(size: 12.5, weight: .bold, monospacedDigit: true)
                .foregroundStyle(Theme.foreground)
                .frame(width: 26, alignment: .trailing)
        }
        .frame(height: 20)
    }

    // MARK: - 3. The chart

    private func chartCard(_ score: ProsodyScore) -> some View {
        let aim = chartAim
        return VStack(alignment: .leading, spacing: 0) {
            Text(headline)
                .scaledFont(size: 18, weight: .bold)
                .foregroundStyle(Theme.foreground)
                .fixedSize(horizontal: false, vertical: true)
            FlowRow(spacing: 14, alignment: .center) {
                ResultKey(mark: .band, text: bandName)
                ResultKey(mark: .line, text: L("あなた"))
                if aim != nil { ResultKey(mark: .aim, text: L("こう言う")) }
            }
            .padding(.top, 6)
            .padding(.bottom, 4)
            WordPitchChart(syllables: word.syllables, band: band, take: verdict.take, trace: verdict.trace,
                           heads: heads(score), aim: aim) { n in bringFix(n) }
            HStack(spacing: 8) {
                ResultPill(title: L("手本"), icon: "play.fill", filled: true) {
                    Task { if let model = await Self.modelAudio(word) { player.play(data: model) } }
                }
                ResultPill(title: L("あなた"), icon: "play.fill") {
                    if !samples.isEmpty { player.play(samples: samples) }
                }
                ResultPill(title: L("交互に"), icon: "arrow.left.arrow.right") {
                    Task {
                        guard let model = await Self.modelAudio(word), !samples.isEmpty else { return }
                        player.play([model, AudioSamples.wav(samples)])
                    }
                }
            }
            .padding(.top, 6)
            HStack(spacing: 8) {
                ForEach(tools) { tool in
                    ResultTool(title: tool.title, icon: tool.icon) { Task { await tool.action() } }
                }
            }
            .padding(.top, 10)
            if ownRangeUnclear {
                Text(L("この語は、高さを動かすと声調がはっきりしなくなるので、元の手本で聞いてください。"))
                    .scaledFont(size: 12)
                    .foregroundStyle(Theme.muted)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 8)
            }
        }
        .resultCard()
        .id("speakFeedback.chart")
    }

    /// The chart's one line: what is off where, or that every syllable is in the range.
    private var headline: String {
        let fix = fixes.first(where: \.drawn) ?? fixes.first
        guard let fix, let issue = fix.pitch ?? fix.length ?? fix.issues.first else {
            return L("どの音節も手本の範囲です")
        }
        let topic = SpeakFeedbackText.topic(issue.kind)
        guard let k = fix.syllable, let char = word.syllables[safe: k]?.char else { return topic }
        return L("「\(char)」: \(topic)")
    }

    /// Whose range the band is.
    private var bandName: String {
        if case .aiVoice? = source { return L("手本の範囲（AI 音声）") }
        return L("手本の範囲（台湾の人）")
    }

    /// Over each syllable: the first thing to fix on it, else ✓ when it is in the range.
    private func heads(_ score: ProsodyScore) -> [WordPitchChart.Head?] {
        let issues = fixes.flatMap(\.issues)
        return word.syllables.indices.map { i -> WordPitchChart.Head? in
            if let issue = issues.first(where: { $0.syllable == i }) {
                return WordPitchChart.Head(ok: false, text: SpeakFeedbackText.topic(issue.kind))
            }
            if let total = score.syllables[safe: i]?.total, total >= ProsodyScore.good {
                return WordPitchChart.Head(ok: true, text: L("手本どおり"))
            }
            return nil
        }
    }

    /// The line to aim for: on the first fix the chart can draw (a pitch or a length on one syllable).
    private var chartAim: WordPitchChart.Aim? {
        guard band != nil, let n = fixes.firstIndex(where: \.drawn), let k = fixes[n].syllable else { return nil }
        let fix = fixes[n]
        return WordPitchChart.Aim(syllable: k, number: n + 1, lines: SpeakFixText.noteLines(fix),
                                  long: fix.length.map { $0.kind != .syllableShort })
    }

    private struct Tool: Identifiable {
        var title: String
        var icon: String
        var action: () async -> Void
        var id: String { icon }
    }

    private var tools: [Tool] {
        var out: [Tool] = []
        if word.syllables.count > 1 {
            out.append(Tool(title: L("音節ごとに"), icon: "chart.bar.fill") { await playBySyllable() })
        }
        out.append(Tool(title: L("ゆっくり"), icon: "tortoise.fill") {
            if let model = await Self.modelAudio(word) { player.play(data: model, rate: SpeakText.slowRate) }
        })
        if let golden {
            out.append(Tool(title: L("自分の声で正しく"), icon: "wand.and.stars") {
                player.play([AudioSamples.wav(golden)])
            })
        }
        if LearnerVoiceRange.current != nil {
            out.append(Tool(title: L("あなたの声の高さで"), icon: "arrow.up.arrow.down") {
                if let made = await modelInYourRange() { player.play(samples: made) }
            })
        }
        return out
    }

    // MARK: - 4. What to fix

    @ViewBuilder
    private var fixesSection: some View {
        if !fixes.isEmpty {
            ResultSectionTitle(title: L("直す所"))
            VStack(spacing: 10) {
                ForEach(Array(fixes.enumerated()), id: \.element.id) { n, fix in
                    let breath = fix.syllable.flatMap { verdict.breaths[safe: $0] }
                    ResultFixRow(number: n + 1, title: SpeakFixText.title(fix, word: word, breath: breath),
                                 how: SpeakFixText.how(fix, breath: breath), flash: flash == n + 1) {
                        Task { await playPart(fix.syllable, model: true) }
                    }
                    .id(Self.fixID(n + 1))
                }
            }
            .accessibilityIdentifier("speakFeedback.issues")
        } else if let polish = diagnosis?.polish {
            let fix = SpeakFix(issues: [polish])
            let breath = polish.syllable.flatMap { verdict.breaths[safe: $0] }
            ResultSectionTitle(title: L("さらに近づけるなら"))
            ResultFixRow(number: nil, title: SpeakFixText.title(fix, word: word, breath: breath),
                         how: SpeakFixText.how(fix, breath: breath)) {
                Task { await playPart(fix.syllable, model: true) }
            }
            .accessibilityIdentifier("speakFeedback.issues")
        }
    }

    static func fixID(_ n: Int) -> String { "speakFeedback.fix.\(n)" }

    /// From the chart's note to its fix: brought into view and outlined for a moment.
    private func bringFix(_ n: Int) {
        withAnimation(.easeInOut(duration: 0.35)) { scroll?.scrollTo(Self.fixID(n), anchor: .center) }
        withAnimation(.easeOut(duration: 0.2)) { flash = n }
        Task {
            try? await Task.sleep(for: .seconds(1.2))
            withAnimation(.easeOut(duration: 0.3)) { if flash == n { flash = nil } }
        }
    }

    // MARK: - Playing

    /// The model moved into the learner's own pitch range (own-voice option A), on the phone.
    private func modelInYourRange() async -> [Float]? {
        if let made = ownRangeModel { return made }
        guard !ownRangeUnclear, let to = LearnerVoiceRange.current, let clip = await ModelVoice.load(word),
              let from = ToneVariants.range(of: clip.take) else { return nil }
        let samples = clip.samples, take = clip.take, word = word
        let made = await Task.detached(priority: .userInitiated) {
            ToneVariants.checkedInRange(samples, take: take, word: word, from: from, to: to, judge: ToneJudge.shared)
        }.value
        ownRangeModel = made
        if made == nil { ownRangeUnclear = true }
        return made
    }

    /// The model to listen to: a native's recording of this word in 発音ラボ when there is one, else the AI voice.
    static func modelAudio(_ word: WordTones) async -> Data? {
        if let native = LabStore.shared.correctTakes().first(where: { $0.headword == word.headword }),
           let data = try? Data(contentsOf: LabStore.audioURL(native.id)) {
            return data
        }
        return await SoundService.shared.pronunciationAudio(for: word.headword)
    }

    /// One syllable of the model or of the learner's try; the whole word for a fix of the whole word.
    private func playPart(_ syllable: Int?, model: Bool) async {
        guard let i = syllable else {
            if model {
                if let data = await Self.modelAudio(word) { player.play(data: data) }
            } else if !samples.isEmpty {
                player.play(samples: samples)
            }
            return
        }
        if model {
            guard let clip = await ModelVoice.load(word) else { return }
            if let part = SyllableClips.slices(clip.samples, take: clip.take)[safe: i], !part.isEmpty { player.play(samples: part) }
        } else {
            guard let raw = verdict.raw, !samples.isEmpty else { return }
            if let part = SyllableClips.slices(samples, take: raw)[safe: i], !part.isEmpty { player.play(samples: part) }
        }
    }

    /// The model's syllable, then the learner's.
    private func playPair(_ i: Int) async {
        guard let clip = await ModelVoice.load(word), let raw = verdict.raw, !samples.isEmpty else { return }
        let model = SyllableClips.slices(clip.samples, take: clip.take)[safe: i] ?? []
        let mine = SyllableClips.slices(samples, take: raw)[safe: i] ?? []
        let clips = [model, mine].filter { !$0.isEmpty }.map { AudioSamples.wav($0) }
        if !clips.isEmpty { player.play(clips, gap: 0.3) }
    }

    /// 學 (model), 學 (you), 校 (model), 校 (you)…
    private func playBySyllable() async {
        guard let clip = await ModelVoice.load(word), let raw = verdict.raw, !samples.isEmpty else { return }
        let model = SyllableClips.slices(clip.samples, take: clip.take)
        let mine = SyllableClips.slices(samples, take: raw)
        let clips = SyllableClips.interleave(model: model, mine: mine).map { AudioSamples.wav($0) }
        player.play(clips, gap: 0.25)
    }
}

/// The result as a page of its own (a sheet from 復習 and the study drills): the blue reaches the top, 閉じる on it.
struct SpeakFeedbackPage: View {
    let verdict: SpeakVerdict
    let word: WordTones
    let band: ProsodyBand?
    var source: ReferenceSource? = nil
    let samples: [Float]
    var golden: [Float]? = nil
    var previous: Int? = nil
    var previousElements: [PronunciationSkill: Int]? = nil
    var count: String? = nil
    /// For the app's previews: a part to open at (`speakFeedback.chart`).
    var startAt: String? = nil
    let onClose: () -> Void

    @State private var player = LabPlayer()

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                SpeakFeedbackView(verdict: verdict, word: word, band: band, source: source, samples: samples, golden: golden,
                                  previous: previous, previousElements: previousElements, player: player,
                                  page: SpeakFeedbackView.Page(count: count, onClose: onClose), scroll: proxy)
                    .frame(maxWidth: 640)
                    .frame(maxWidth: .infinity)
            }
            .background {
                // Blue above (where the page is pulled down), paper below.
                VStack(spacing: 0) {
                    ResultHeroBackground().frame(height: 360)
                    ResultStyle.paper
                }
                .ignoresSafeArea()
            }
            .task {
                guard let startAt else { return }
                try? await Task.sleep(for: .milliseconds(150))
                proxy.scrollTo(startAt, anchor: .top)
            }
        }
        .onDisappear { player.stop() }
    }
}

// MARK: - The words

/// What each kind of gap is called, how it is measured, how to fix it and why (the research behind it).
enum SpeakFeedbackText {
    /// The catch's tiers (the same words as 発音でキャッチ).
    static func tierName(_ tier: PronunciationCatch.Tier) -> String {
        switch tier {
        case .nice: L("ナイス！")
        case .great: L("グレート！")
        case .excellent: L("エクセレント！")
        }
    }

    static func topic(_ kind: SpeakIssue.Kind) -> String {
        switch kind {
        case .pitchLow: L("声が低い")
        case .pitchHigh: L("声が高い")
        case .riseShort: L("上がりが足りない")
        case .riseWrongWay: L("上がらずに下がっている")
        case .fallShort: L("下がりが足りない")
        case .startLow: L("下がり始めが低い")
        case .notLowEnough: L("低さが足りない")
        case .tailRise: L("最後が上がっている")
        case .notLevel: L("高さが平らでない")
        case .sandhi33: L("第3声のまま（第2声に変える所）")
        case .followShape: L("高さの動きが違う")
        case .neutralLong: L("軽声が長い")
        case .syllableLong: L("長すぎる")
        case .syllableShort: L("短すぎる")
        case .tempoSlow: L("全体が遅い")
        case .tempoFast: L("全体が速い")
        case .louder: L("弱すぎる")
        case .softer: L("強すぎる")
        case .breathShort: L("息が足りない（有気音）")
        case .breathLong: L("息が多すぎる（無気音）")
        case .consonantSound: L("子音が違う音に聞こえる")
        case .vowelSound: L("母音が違う音に聞こえる")
        }
    }

    static func number(_ v: Double) -> String { String(format: "%.1f", v) }

    /// +1.2 / −0.4 (levels).
    static func signed(_ v: Double) -> String {
        let r = (v * 10).rounded() / 10
        return r > 0 ? "+" + number(r) : r < 0 ? "−" + number(-r) : number(0)
    }

    static func percent(_ v: Double) -> String { "\(Int((v * 100).rounded()))" }

    /// The learner's number and the natives', in words.
    static func measure(_ issue: SpeakIssue, breath: ConsonantScore.Breath?, syllables: Int) -> String {
        let a = issue.mine, b = issue.model
        switch issue.kind {
        case .pitchLow, .pitchHigh:
            return L("平均の高さ: あなた \(number(a))・手本 \(number(b))（1〜5）")
        case .notLowEnough:
            return L("一番低い所: あなた \(number(a))・手本 \(number(b))（1〜5）")
        case .startLow:
            return L("下がり始め: あなた \(number(a))・手本 \(number(b))（1〜5）")
        case .riseShort, .riseWrongWay, .sandhi33:
            if a < 0 { return L("あなたは \(number(-a)) 下がっています（手本は \(number(b)) 上がります）") }
            return L("上がり幅: あなた \(number(a))・手本 \(number(b))")
        case .fallShort:
            return L("下がり幅: あなた \(number(a))・手本 \(number(b))")
        case .tailRise, .notLevel, .followShape:
            return L("高さの動き: あなた \(signed(a))・手本 \(signed(b))（＋は上がり、−は下がり）")
        case .neutralLong, .syllableLong, .syllableShort:
            if syllables > 1 {
                return L("言葉の中の長さ: あなた \(percent(a))%・手本 \(percent(b))%")
            }
            return L("長さ: あなた \(number(a)) 秒・手本 \(number(b)) 秒")
        case .tempoSlow, .tempoFast:
            return L("長さ: あなた \(number(a)) 秒・手本 \(number(b)) 秒")
        case .louder, .softer:
            let d = Int(abs(a - b).rounded())
            return a < b ? L("強さ: 手本より \(d) dB 弱い") : L("強さ: 手本より \(d) dB 強い")
        case .breathShort:
            if breath?.vot == nil { return L("息: 聞こえませんでした・目安 50〜90 ミリ秒") }
            return L("息: あなた \(Int(a.rounded())) ミリ秒・目安 50〜90 ミリ秒")
        case .breathLong:
            return L("息: あなた \(Int(a.rounded())) ミリ秒・目安 30 ミリ秒未満")
        case .consonantSound, .vowelSound:
            let wanted = PhoneEar.display(issue.wanted ?? "")
            return L("「\(wanted)」らしさ: あなた \(percent(a))%・ネイティブは \(percent(b))% 以上")
        }
    }

    /// How to fix it, on its syllable.
    static func fix(_ issue: SpeakIssue, word: WordTones, breath: ConsonantScore.Breath?) -> String {
        let s = issue.syllable.map { word.label($0) } ?? ""
        let initial = breath?.initial ?? ""
        switch issue.kind {
        case .pitchLow: return L("「\(s)」を、もっと高い声で言いましょう")
        case .pitchHigh: return L("「\(s)」を、もっと低い声で言いましょう")
        case .riseShort: return L("「\(s)」は低めから始めて、最後に向けてぐっと上げましょう。「えっ？」と聞き返す時の上がり方です")
        case .riseWrongWay: return L("「\(s)」は上がる声調です。低めから「えっ？」と聞き返すように上げましょう")
        case .fallShort: return L("「\(s)」は一番高い所から、一気に下まで落としましょう。きっぱり言い切る感じです")
        case .startLow: return L("「\(s)」は、もっと高い所から下げ始めましょう")
        case .notLowEnough: return L("「\(s)」は、声の一番低い所まで下げましょう。台湾の第3声は低く下がるだけで、最後は上げません")
        case .tailRise: return L("「\(s)」の最後を上げずに、低いまま終えましょう")
        case .notLevel: return L("「\(s)」は、高さを変えずにまっすぐ伸ばしましょう")
        case .sandhi33: return L("「\(s)」は次も第3声なので、第2声のように上げて言いましょう（nǐ hǎo → ní hǎo）")
        case .followShape: return L("「\(s)」の高さの動きを、青い帯に合わせましょう")
        case .neutralLong: return L("「\(s)」は軽声です。前の音節の半分ほどの長さで、短く軽く添えましょう")
        case .syllableLong: return L("「\(s)」を、もう少し短く言いましょう")
        case .syllableShort: return L("「\(s)」を、もう少し長く伸ばしましょう")
        case .tempoSlow: return L("全体をもう少し速く、ひと息で言いましょう（手本は約 \(SpeakText.seconds(issue.model)) 秒）")
        case .tempoFast: return L("全体をもう少しゆっくり言いましょう（手本は約 \(SpeakText.seconds(issue.model)) 秒）")
        case .louder: return L("「\(s)」を、もう少し強く言いましょう")
        case .softer: return L("「\(s)」を、軽く弱めに言いましょう")
        case .breathShort:
            return L("「\(s)」の \(initial) は、息を強く出す音です。口の前に手をかざして、息が当たるのを感じながら言いましょう")
        case .breathLong:
            return L("「\(s)」の \(initial) は、息を出さない音です。息をためずに、声と同時に出しましょう")
        case .consonantSound:
            let heard = L("「\(s)」の子音が「\(PhoneEar.display(issue.heard ?? ""))」に聞こえます。")
            return heard + soundAdvice(issue.wanted ?? "", part: .initial)
        case .vowelSound:
            let heard = L("「\(s)」の母音が「\(PhoneEar.display(issue.heard ?? ""))」に聞こえます。")
            return heard + soundAdvice(issue.wanted ?? "", part: .final)
        }
    }

    /// How to make the sound the word wants (one line; the same words as the 3D lab where it has them).
    static func soundAdvice(_ wanted: String, part: PhoneEar.Part) -> String {
        if part == .initial {
            switch wanted {
            case "zh", "ch", "sh":
                return L("舌先を上の歯ぐきの後ろへ立てましょう。舌の真ん中は上げません（『シ』にしない）。台湾では強く反らなくて大丈夫です。")
            case "r": return L("舌先を上げたまま、どこにも当てずに、弾かずに声を伸ばしましょう。")
            case "z", "c", "s": return L("舌先を上の前歯の裏に近づけて、すき間から息を出しましょう。舌先は立てません。")
            case "j", "q", "x": return L("舌先を下の前歯の裏に付け、舌の真ん中を上あごに近づけて、唇を横に引きましょう。")
            case "f": return L("上の歯で下唇を軽くかんで、息を出しましょう。")
            case "h": return L("唇も歯も使わず、のどの奥で息をこすりましょう（下唇はかみません）。")
            case "n": return L("舌先を上の歯ぐきに付けたまま、鼻から声を出しましょう。")
            case "l": return L("舌先を上の歯ぐきに付けて、舌の両わきから声を出しましょう。鼻には抜きません。")
            case "p", "t", "k":
                return L("口の前に手を当てて、息がはっきり当たるくらい強く出してから声を出しましょう。")
            case "b", "d", "g": return L("息を出さずに、すぐ声を出しましょう（濁った音にはしません）。")
            default: return L("手本をよく聞いて、「\(PhoneEar.display(wanted))」の音をまねしましょう。")
            }
        }
        switch wanted {
        case "v", "ve", "van", "vn": return L("「イ」の舌のまま、唇を小さく丸めて前に突き出しましょう。")
        case "e": return L("口を半分開け、唇は丸めずに、のどの奥で「ウ」と「オ」の間の音を出しましょう。")
        case "u": return L("唇を小さく丸めて前に突き出し、舌の奥を上げましょう（日本語の「ウ」より丸く）。")
        case "uo": return L("丸く突き出した唇の「ウ」から、口を開いて「オ」へ移りましょう。")
        case "ou": return L("「オ」から、唇をすぼめて「ウ」へ移りましょう。")
        case "-i(zh)": return L("舌は zh・ch・sh の形のまま、声だけ伸ばしましょう（「イ」にしない）。")
        case "-i(z)": return L("舌は z・c・s の形のまま、口を横に引いて声だけ出しましょう（「イ」にしない）。")
        default:
            if wanted.hasSuffix("ng") { return L("最後は口を開けたまま、舌の奥を上あごの奥に付けて終えましょう。") }
            if wanted.hasSuffix("n") { return L("最後に舌先を上の歯ぐきにぴたっと付けて終えましょう。") }
            return L("手本をよく聞いて、「\(PhoneEar.display(wanted))」の音をまねしましょう。")
        }
    }

    /// Why it matters, from the research.
    static func why(_ kind: SpeakIssue.Kind) -> String {
        switch kind {
        case .riseShort, .riseWrongWay:
            L("第2声は、上がりがはっきりしないと第3声に聞こえます。日本語を話す人は第2声と第3声を取り違えやすいことが、研究で分かっています（Tu ほか 2014、Chang ほか 2006）。")
        case .notLowEnough, .tailRise:
            L("台湾の第3声は、低く下がる形がふつうです（最後を上げるのは、ゆっくり強調して言う時など）。低さが足りないと、第2声や第1声に聞こえることがあります。")
        case .fallShort, .startLow:
            L("第4声は、高い所から低い所まで一気に下がる声調です。下がり幅が小さいと、平らな第1声との違いが伝わりにくくなります。")
        case .pitchLow, .pitchHigh, .notLevel:
            L("声調は、自分の声の高さの幅の中のどこで言うかで聞き分けられます。このアプリは、あなたの声の幅を 1〜5 にして、手本と同じ目盛りで比べています。")
        case .sandhi33:
            L("第3声が2つ続くと、前の第3声は第2声に変わります（変調）。ネイティブはいつもこう言うので、変えないと不自然に聞こえます。")
        case .followShape:
            L("中国語は、声の高さの形で意味が変わります。聞き手は、高さの動きを一番の手がかりにしています（Tseng 1986 ほか）。")
        case .neutralLong:
            L("軽声は、ふつうの音節の5〜6割ほどの長さで言われます。強さより、短さが軽声らしさの一番の手がかりです（Lin・Yan 1980）。")
        case .syllableLong, .syllableShort, .tempoSlow, .tempoFast:
            L("長さは、高さの次に大切な手がかりです。音節の長さの割合がずれると、リズムが不自然に聞こえます。")
        case .louder, .softer:
            L("強さは、高さや長さより弱い手がかりです。それでも強弱の形がそろうと、より自然に聞こえます。")
        case .consonantSound, .vowelSound:
            L("子音や母音が1つ変わると、別の言葉になります（zhī「知」と zī「資」など）。この判定は、中国語の音声で学習した AI が、音節ごとに「どの音に聞こえるか」を出しています。")
        case .breathShort, .breathLong:
            L("p・t・k・q・ch・c（有気音）と b・d・g・j・zh・z（無気音）は、息の量だけで別の言葉になります。有気音の息は、ふつう 0.05〜0.09 秒続きます（Lee 2015）。日本語を話す人は、言葉の途中の有気音の息が弱くなりやすいことが知られています。")
        }
    }
}
