import SwiftUI
import UIKit

/// The result of reading a sentence aloud (「文を読む」), in the look the owner chose on 2026-12-08 (第6版, 「おけこれで
/// すすむて」 — https://claude.ai/artifact/FwtmuSVT7sDFqtekgnChDJ, the sentence screen):
/// 1. the blue: the sentence and its model, the total on the left, 通じる度・区切り・速さ on the right (抑揚 is drawn
///    only, リズム is 準備中), and one line: understood, 前回 → 今回;
/// 2. 語ごとの結果: each word heard or not;
/// 3. the chart (`SentencePitchChart`): the learner's melody on their real time, the model's next to it, the pauses as
///    grey bands with their seconds, the commas, and the two lengths;
/// 4. what to fix, at most three, one line of what and one of how.
/// In builds with the AI's model (2026-12-09), each syllable has its place, and the page also has 声調 and 子音・母音
/// inside the sentence: their bars on the blue (the number is then ネイティブ度), each syllable with what sounded off,
/// and the surest of those among the things to fix (`SentenceAccuracy`). Which word a pause cut and the rhythm are
/// still not shown.
///
/// The learning mode opens the same page on a sentence said there (`SpokenSentenceSheet`): `onNext` and `onAgain` nil
/// leave one 閉じる.
struct SentenceResultPage: View {
    let sentence: SentenceReading.Sentence
    let reading: SentenceReadingView.Reading
    let modelLine: [Double?]
    let modelProsody: SentenceProsody?
    /// 「2 / 5」.
    let count: String
    /// The total of this sentence's reading before (「前回 55 → 63」).
    let previous: Int?
    let isLast: Bool
    let modelAudio: Data?
    let player: LabPlayer
    let onClose: () -> Void
    var onNext: (() -> Void)? = nil
    var onAgain: (() -> Void)? = nil

    @State private var flash: Int?

    private var elements: SentenceResultPlan.Elements {
        SentenceResultPlan.elements(reading.prosody, share: reading.share, accuracy: reading.accuracy)
    }

    private var total: Int { SentenceResultPlan.total(elements) }
    private var pauses: [SentenceResultPlan.Pause] { SentenceResultPlan.pauses(reading.prosody, sentence: sentence.text) }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(spacing: -22) {
                    hero
                    paper(proxy)
                        .padding(.horizontal, 16)
                        .padding(.top, 2)
                        .padding(.bottom, 24)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(ResultStyle.paper,
                                    in: UnevenRoundedRectangle(topLeadingRadius: 26, topTrailingRadius: 26, style: .continuous))
                        .zIndex(1)
                }
                .frame(maxWidth: 640)
                .frame(maxWidth: .infinity)
            }
            .background {
                VStack(spacing: 0) {
                    ResultHeroBackground().frame(height: 360)
                    ResultStyle.paper
                }
                .ignoresSafeArea()
            }
            .safeAreaInset(edge: .bottom, spacing: 0) { footer }
        }
        .accessibilityIdentifier("sentenceReading.result")
    }

    // MARK: - 1. The blue

    private var hero: some View {
        VStack(alignment: .leading, spacing: 0) {
            ResultTopBar(title: L("発音の結果"), count: count, onClose: onClose)
                .padding(.top, 6)
            HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(verbatim: sentence.text)
                        .scaledFont(size: 23, weight: .semibold)
                        .kerning(0.5)
                        .lineSpacing(3)
                        .foregroundStyle(.white)
                        .fixedSize(horizontal: false, vertical: true)
                    if let t = sentence.translation?.trimmingCharacters(in: .whitespacesAndNewlines), !t.isEmpty {
                        Text(t)
                            .scaledFont(size: 14)
                            .foregroundStyle(ResultStyle.soft)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Button {
                    if let modelAudio { player.play(data: modelAudio) }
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
            .padding(.horizontal, 20)
            .padding(.top, 4)
            .padding(.bottom, 10)
            ResultScoreBlock(cap: elements.hasAccuracy ? L("ネイティブ度") : L("総合"), score: total) {
                flowBars
            } meta: {
                metaRow.padding(.trailing, 12)
            }
            .padding(.leading, 20)
            .padding(.trailing, 8)
            .padding(.bottom, 38)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(ResultHeroBackground())
        .denseTypeSizeCap()
        .accessibilityIdentifier("sentenceReading.score")
    }

    /// 通じる度・区切り・速さ, then 抑揚 (drawn only) and リズム (準備中). With the tones and sounds measured: 通じる度・声調・
    /// 子音・母音・区切り・速さ. A free answer has no 通じる度 (the sentence is what the phone heard).
    private var flowBars: some View {
        VStack(spacing: 2) {
            if !reading.free { flowRow(L("通じる度"), value: elements.understood) }
            if elements.hasAccuracy {
                flowRow(L("声調"), value: elements.tone)
                flowRow(L("子音・母音"), value: elements.sound)
            }
            flowRow(L("区切り"), value: elements.pauses)
            flowRow(L("速さ"), value: elements.speed)
            if !elements.hasAccuracy {
                flowRow(L("抑揚"), note: L("絵のみ"))
                flowRow(L("リズム"), note: L("準備中"))
            }
        }
        .padding(.leading, 6)
        .padding(.trailing, 4)
        .padding(.vertical, 8)
    }

    private func flowRow(_ name: String, value: Int? = nil, note: String? = nil) -> some View {
        let measured = value != nil
        return HStack(spacing: 8) {
            Text(name)
                .scaledFont(size: 13, weight: .semibold)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .frame(width: 62, alignment: .leading)
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(.white.opacity(0.22))
                    if let value {
                        Capsule().fill(.white)
                            .frame(width: max(4, geo.size.width * CGFloat(min(max(value, 0), 100)) / 100))
                    }
                }
            }
            .frame(height: 6)
            Text(verbatim: value.map { "\($0)" } ?? (note ?? "—"))
                .scaledFont(size: measured ? 17 : 12, weight: measured ? .bold : .semibold, monospacedDigit: true)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .frame(width: 44, alignment: .trailing)
        }
        .foregroundStyle(measured ? Color.white : ResultStyle.faint)
        .frame(height: 30)
        .accessibilityElement(children: .combine)
    }

    private var metaRow: some View {
        FlowRow(spacing: 14, alignment: .center) {
            if let heard = heardLine {
                Label(heard.text, systemImage: heard.icon)
            }
            if let previous {
                Label(L("前回 \(previous) → \(total)"),
                      systemImage: total > previous ? "arrow.up" : (total < previous ? "arrow.down" : "equal"))
            }
        }
        .scaledFont(size: 12.5, weight: .semibold)
        .foregroundStyle(.white)
        .labelStyle(.titleAndIcon)
    }

    private var heardLine: (text: String, icon: String)? {
        switch reading.understood {
        case .yes: return (text: L("伝わりました"), icon: "checkmark.circle.fill")
        case .almost: return (text: L("ほぼ伝わりました"), icon: "checkmark.circle")
        case .hard: return (text: L("伝わりにくい所がありました"), icon: "questionmark.circle.fill")
        case nil: return nil
        }
    }

    // MARK: - The paper

    private func paper(_ proxy: ScrollViewProxy) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            if reading.understood != nil, !reading.words.isEmpty {
                ResultSectionTitle(title: L("語ごとの結果"))
                wordChips
            } else if reading.free, let heardText = reading.heardText, !heardText.isEmpty {
                ResultSectionTitle(title: L("聞き取った文"))
                Text(verbatim: heardText)
                    .scaledFont(size: 20, weight: .semibold)
                    .foregroundStyle(Theme.foreground)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .resultCard()
            }
            if let accuracy = reading.accuracy, accuracy.syllables.contains(where: { $0.toneChance != nil || !$0.sounds.isEmpty }) {
                ResultSectionTitle(title: L("音ごとの結果"))
                syllableChips(accuracy)
            }
            ResultSectionTitle(title: L("グラフで比べる"))
            chartCard(proxy)
            fixesSection
        }
    }

    // MARK: - 2. Each word

    private var wordChips: some View {
        VStack(alignment: .leading, spacing: 8) {
            FlowRow(spacing: 7, alignment: .center) {
                ForEach(Array(reading.words.enumerated()), id: \.offset) { _, word in
                    HStack(spacing: 6) {
                        Circle()
                            .fill(word.heard ? ResultStyle.accent : ResultStyle.pale)
                            .frame(width: 8, height: 8)
                        Text(verbatim: word.text)
                            .scaledFont(size: 17, weight: .semibold)
                            .foregroundStyle(Theme.foreground)
                        if !word.heard {
                            Text(L("聞き取れず"))
                                .scaledFont(size: 11, weight: .bold)
                                .foregroundStyle(ResultStyle.text)
                        }
                    }
                    .padding(.leading, 10)
                    .padding(.trailing, 12)
                    .frame(minHeight: 40)
                    .background(Theme.card, in: .rect(cornerRadius: 14, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .stroke(ResultStyle.accent, lineWidth: word.heard ? 0 : 1.5)
                    }
                    .accessibilityElement(children: .combine)
                }
            }
            if let heardText = reading.heardText, !heardText.isEmpty {
                Text(L("聞き取った文: \(heardText)"))
                    .scaledFont(size: 12.5)
                    .foregroundStyle(Theme.muted)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 4)
            }
        }
        .accessibilityIdentifier("sentenceReading.words")
    }

    // MARK: - 2b. Each syllable (with the AI's model)

    /// Every syllable with its reading; one that sounded off is ringed, with what it sounded like under it: the
    /// consonant or vowel heard as another (「zh → z」), or the tone it may have been heard as (「第2声?」).
    private func syllableChips(_ accuracy: SentenceAccuracy) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            FlowRow(spacing: 6, alignment: .center) {
                ForEach(Array(accuracy.syllables.enumerated()), id: \.offset) { _, s in
                    let note = Self.note(s)
                    VStack(spacing: 1) {
                        Text(verbatim: s.pinyin)
                            .scaledFont(size: 11.5, weight: .medium)
                            .foregroundStyle(Theme.muted)
                        Text(verbatim: s.char)
                            .scaledFont(size: 21, weight: .semibold)
                            .foregroundStyle(Theme.foreground)
                        Text(verbatim: note ?? " ")
                            .scaledFont(size: 11, weight: .bold)
                            .foregroundStyle(ResultStyle.text)
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)
                    }
                    .padding(.horizontal, 7)
                    .padding(.vertical, 6)
                    .frame(minWidth: 44)
                    .background(note != nil ? ResultStyle.tint : Theme.card, in: .rect(cornerRadius: 13, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: 13, style: .continuous)
                            .stroke(ResultStyle.accent, lineWidth: note != nil ? 1.5 : 0)
                    }
                    .accessibilityElement(children: .combine)
                }
            }
            Text(L("音節ごとに、台湾の人にその声調・その子音と母音に聞こえるかを確かめています。印の無い音節は、そのままで大丈夫です。"))
                .scaledFont(size: 12.5)
                .foregroundStyle(Theme.muted)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 4)
        }
        .accessibilityIdentifier("sentenceReading.syllables")
    }

    /// What a syllable sounded like when it sounded off (nil: nothing to mark).
    static func note(_ s: SentenceSyllable) -> String? {
        if let v = s.soundOff { return "\(PhoneEar.display(v.wanted)) → \(PhoneEar.display(v.heard))" }
        if s.toneOff, let heard = s.toneHeard, heard != s.said { return "\(ToneLabel.name(heard))?" }
        return s.toneOff ? "?" : nil
    }

    // MARK: - 3. The chart

    private func chartCard(_ proxy: ScrollViewProxy) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(headline)
                .scaledFont(size: 18, weight: .bold)
                .foregroundStyle(Theme.foreground)
                .fixedSize(horizontal: false, vertical: true)
            FlowRow(spacing: 14, alignment: .center) {
                ResultKey(mark: .band, text: L("手本（AI 音声）"))
                ResultKey(mark: .line, text: L("あなた"))
                if !reading.prosody.pauseSpans.isEmpty { ResultKey(mark: .pause, text: L("止まった所")) }
            }
            .padding(.top, 6)
            .padding(.bottom, 4)
            SentencePitchChart(reading: reading, sentence: sentence.text, modelLine: modelLine,
                               modelProsody: modelProsody, note: chartNote) { n in bringFix(n, proxy) }
            HStack(spacing: 8) {
                ResultPill(title: L("手本"), icon: "play.fill", filled: true) {
                    if let modelAudio { player.play(data: modelAudio) }
                }
                ResultPill(title: L("あなた"), icon: "play.fill") {
                    if !reading.samples.isEmpty { player.play(samples: reading.samples) }
                }
                ResultPill(title: L("交互に"), icon: "arrow.left.arrow.right") {
                    var clips: [Data] = []
                    if let modelAudio { clips.append(modelAudio) }
                    if !reading.samples.isEmpty { clips.append(AudioSamples.wav(reading.samples)) }
                    if !clips.isEmpty { player.play(clips, gap: 0.5) }
                }
            }
            .padding(.top, 6)
            HStack(spacing: 8) {
                ResultTool(title: L("ゆっくり"), icon: "tortoise.fill") {
                    if let modelAudio { player.play(data: modelAudio, rate: 0.75) }
                }
                if let fixed = reading.fixed {
                    ResultTool(title: L("直したあなた"), icon: "wand.and.stars") {
                        if !fixed.isEmpty { player.play(samples: fixed) }
                    }
                }
            }
            .padding(.top, 10)
        }
        .resultCard()
        .accessibilityIdentifier("sentenceReading.melody")
    }

    /// The chart's one line.
    private var headline: String {
        let wrong = pauses.filter { !$0.atComma }.count
        if wrong > 0 { return L("文の途中で \(wrong) 回止まっています") }
        if elements.pauses < 100 { return L("「，」の所の間が多めです") }
        if elements.speed < 100 { return L("台湾の人より ゆっくりです") }
        return L("速さと区切りは、台湾の人と同じくらいです")
    }

    /// The note on the chart: the longest pause that is not at a comma, numbered as its fix.
    private var chartNote: SentencePitchChart.Note? {
        guard let n = fixes.firstIndex(where: { $0.kind == .pauses }),
              let longest = pauses.filter({ !$0.atComma }).max(by: { $0.length < $1.length }) else { return nil }
        return SentencePitchChart.Note(number: n + 1, time: (longest.start + longest.end) / 2,
                                       lines: [L("ここで止まらない"), L("\(SpeakText.seconds(longest.length)) 秒 止まった")])
    }

    // MARK: - 4. What to fix

    struct Fix: Equatable {
        enum Kind { case unheard, sound, tone, pauses, speed }
        var kind: Kind
        var title: String
        var how: String
    }

    /// At most three: words the phone did not hear (the minimum is to be understood), then — with the AI's model — the
    /// surest syllables that sounded off (a consonant or vowel heard as another sound, a tone heard as another; two of
    /// them when every word was heard, else one), the pauses, the speed.
    private var fixes: [Fix] { Self.fixes(reading, sentence: sentence.text) }

    /// The same for any reading (the learning mode's badge shows the first one).
    static func fixes(_ reading: SentenceReadingView.Reading, sentence: String) -> [Fix] {
        let elements = SentenceResultPlan.elements(reading.prosody, share: reading.share, accuracy: reading.accuracy)
        let pauses = SentenceResultPlan.pauses(reading.prosody, sentence: sentence)
        var out: [Fix] = []
        let missed = reading.words.filter { !$0.heard }.map(\.text)
        if reading.understood != nil, reading.understood != .yes, let first = missed.first {
            let title = missed.count > 1 ? L("「\(first)」と「\(missed[1])」をはっきり言う") : L("「\(first)」をはっきり言う")
            out.append(Fix(kind: .unheard, title: title,
                           how: L("手本を聞いて、「\(first)」だけを何回か言ってから、文で読みます。")))
        }
        if let accuracy = reading.accuracy {
            for k in accuracy.marked.prefix(out.isEmpty ? 2 : 1) {
                let s = accuracy.syllables[k]
                let label = "\(s.char) \(s.pinyin)"
                if let v = s.soundOff {
                    let heard = PhoneEar.display(v.heard)
                    out.append(Fix(kind: .sound,
                                   title: v.part == .initial ? L("「\(label)」の子音が「\(heard)」に聞こえます。")
                                                             : L("「\(label)」の母音が「\(heard)」に聞こえます。"),
                                   how: L("手本を聞いて、「\(s.char)」だけを何回か言ってから、文で読みます。")))
                } else if let heard = s.toneHeard, heard != s.said {
                    out.append(Fix(kind: .tone,
                                   title: L("「\(label)」が\(ToneLabel.name(heard))に聞こえたかもしれません"),
                                   how: s.said != s.tone
                                       ? L("第3声が続く時、前の第3声は第2声で言います。")
                                       : L("ここは\(ToneLabel.name(s.said))です。手本を聞いて、「\(s.char)」の前後と一緒に言い直します。")))
                }
            }
        }
        if elements.pauses < 100 {
            let commas = !SentenceResultPlan.commaShares(sentence).isEmpty
            if pauses.contains(where: { !$0.atComma }) {
                out.append(Fix(kind: .pauses, title: L("文の途中で止まらない"),
                               how: commas ? L("意味のまとまりごとに続けて読み、間は「，」の所だけで取ります。")
                                           : L("意味のまとまりごとに、ひと息で続けて読みます。")))
            } else {
                out.append(Fix(kind: .pauses, title: L("「，」の間は短く"),
                               how: L("「，」では軽く息をつぐだけにして、すぐ続けます。")))
            }
        }
        if elements.speed < 100 {
            out.append(Fix(kind: .speed, title: L("もう少し速く"),
                           how: reading.fixed != nil ? L("「直したあなた」を聞いて、その速さで読みます。")
                                                     : L("手本の後について、同じ速さで読みます。")))
        }
        return Array(out.prefix(3))
    }

    @ViewBuilder
    private var fixesSection: some View {
        let list = fixes
        if !list.isEmpty {
            ResultSectionTitle(title: L("直す所"))
            VStack(spacing: 10) {
                ForEach(Array(list.enumerated()), id: \.offset) { n, fix in
                    ResultFixRow(number: n + 1, title: fix.title, how: fix.how, flash: flash == n + 1) {
                        if let modelAudio { player.play(data: modelAudio) }
                    }
                    .id(Self.fixID(n + 1))
                }
            }
            .accessibilityIdentifier("sentenceReading.fixes")
        }
    }

    static func fixID(_ n: Int) -> String { "sentenceReading.fix.\(n)" }

    private func bringFix(_ n: Int, _ proxy: ScrollViewProxy) {
        withAnimation(.easeInOut(duration: 0.35)) { proxy.scrollTo(Self.fixID(n), anchor: .center) }
        withAnimation(.easeOut(duration: 0.2)) { flash = n }
        Task {
            try? await Task.sleep(for: .seconds(1.2))
            withAnimation(.easeOut(duration: 0.3)) { if flash == n { flash = nil } }
        }
    }

    // MARK: - The buttons

    private var footer: some View {
        HStack(spacing: 10) {
            if let onNext {
                Button(action: onNext) {
                    Text(isLast ? L("結果を見る") : L("次へ"))
                        .scaledFont(size: 16, weight: .semibold)
                        .foregroundStyle(Theme.foreground)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                        .padding(.horizontal, 22)
                        .frame(height: 52)
                        .background(Theme.card, in: Capsule())
                        .shadow(color: .black.opacity(0.06), radius: 7, y: 4)
                }
                .buttonStyle(PressableStyle())
                .accessibilityIdentifier("sentenceReading.next")
            }
            if let onAgain {
                Button(action: onAgain) {
                    Label(L("もう一度読む"), systemImage: "mic.fill")
                        .scaledFont(size: 16, weight: .semibold)
                        .foregroundStyle(.white)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                        .frame(maxWidth: .infinity)
                        .frame(height: 52)
                        .background(ResultStyle.accent, in: Capsule())
                }
                .buttonStyle(PressableStyle())
                .accessibilityIdentifier("sentenceReading.again")
            }
            if onNext == nil, onAgain == nil {
                Button(action: onClose) {
                    Text(L("閉じる"))
                        .scaledFont(size: 16, weight: .semibold)
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity)
                        .frame(height: 52)
                        .background(ResultStyle.accent, in: Capsule())
                }
                .buttonStyle(PressableStyle())
                .accessibilityIdentifier("sentenceReading.close")
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 16)
        .padding(.bottom, 8)
        .frame(maxWidth: 640)
        .frame(maxWidth: .infinity)
        .background {
            LinearGradient(stops: [.init(color: ResultStyle.paper.opacity(0), location: 0),
                                   .init(color: ResultStyle.paper, location: 0.38)],
                           startPoint: .top, endPoint: .bottom)
                .ignoresSafeArea(edges: .bottom)
        }
    }
}

/// A sentence's melody on the learner's real time (第6版): levels 1–5 with their lines and seconds along the bottom
/// (owner: 「音の波形を書くときは必ずグラフの横線を引いて」); the model's melody as a pale band (the AI voice, put on the
/// learner's time where each speaks: `SentenceResultPlan.modelOnLearner`); the learner's line deep blue; each pause a
/// grey band with its seconds; each comma a dashed line; one numbered note at the pause to fix; under it the model's and
/// the learner's speech with their lengths. One blue, nothing moves.
struct SentencePitchChart: View {
    struct Note: Equatable {
        var number: Int
        /// Seconds from the start of the learner's speech.
        var time: Double
        var lines: [String]
    }

    let reading: SentenceReadingView.Reading
    let sentence: String
    let modelLine: [Double?]
    let modelProsody: SentenceProsody?
    var note: Note? = nil
    var onNote: ((Int) -> Void)? = nil

    static let height: CGFloat = 322

    var body: some View {
        GeometryReader { geo in
            let plan = SentenceChartPlan(width: geo.size.width, chart: self)
            ZStack(alignment: .topLeading) {
                Canvas { ctx, _ in plan.draw(&ctx) }
                    .accessibilityElement()
                    .accessibilityLabel(L("文の声の高さと間のグラフ"))
                if let box = plan.noteBox, let note, let onNote {
                    Button { onNote(note.number) } label: {
                        Color.clear.contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .frame(width: box.width + 12, height: box.height + 12)
                    .position(x: box.midX, y: box.midY)
                    .accessibilityLabel(L("直す所 \(note.number) へ"))
                }
            }
        }
        .frame(height: Self.height)
    }
}

/// Where everything of the sentence chart goes for one width.
private struct SentenceChartPlan {
    let chart: SentencePitchChart
    let left: CGFloat = 28
    let right: CGFloat
    /// Level 5 and level 1.
    let top: CGFloat = 40
    let bottom: CGFloat = 176
    let laneModel: CGFloat = 270
    let laneYou: CGFloat = 302
    let tEnd: Double
    let ticks: [Double]
    let step: Double
    let learnerLength: Double
    let modelLength: Double?
    let pauses: [SentenceResultPlan.Pause]
    let commas: [(time: Double, paused: Bool)]
    let modelRuns: [[(t: Double, level: Double)]]
    let noteBox: CGRect?

    init(width: CGFloat, chart: SentencePitchChart) {
        self.chart = chart
        right = max(width - 8, 120)
        let p = chart.reading.prosody
        let learnerLength = max(0, p.end - p.start)
        self.learnerLength = learnerLength
        let modelLength = chart.modelProsody.map { max(0, $0.end - $0.start) }
        self.modelLength = modelLength
        let longest = max(0.6, learnerLength, modelLength ?? 0)
        let step: Double = longest <= 2.2 ? 0.5 : (longest <= 6 ? 1 : 2)
        let tEnd = (longest * 1.04 / step).rounded(.up) * step
        self.step = step
        self.tEnd = tEnd
        ticks = stride(from: 0, through: tEnd + step / 4, by: step).map { $0 }
        pauses = SentenceResultPlan.pauses(p, sentence: chart.sentence)
        commas = SentenceResultPlan.commaTimes(p, sentence: chart.sentence)
        modelRuns = SentenceResultPlan.modelOnLearner(chart.modelLine, model: chart.modelProsody, learner: p)
        if let note = chart.note {
            let h = ChartNote.height(lines: note.lines.count)
            let w = min(ChartNote.width(note.lines), right - left - 4)
            let x = Self.x(note.time, left: left, right: right, tEnd: tEnd)
            let bx = min(max(x - w * 0.4, left + 2), right - w - 2)
            noteBox = CGRect(x: bx, y: bottom + 30, width: w, height: h)
        } else {
            noteBox = nil
        }
    }

    static func x(_ t: Double, left: CGFloat, right: CGFloat, tEnd: Double) -> CGFloat {
        left + (right - left) * CGFloat(max(0, t) / max(tEnd, 0.01))
    }

    func x(_ t: Double) -> CGFloat { Self.x(t, left: left, right: right, tEnd: tEnd) }

    func y(_ level: Double) -> CGFloat {
        let v = min(max(level, 0.75), 5.25)
        return top + CGFloat(5 - v) * (bottom - top) / 4
    }

    func draw(_ ctx: inout GraphicsContext) {
        pauseBands(&ctx)
        grid(&ctx)
        commaLines(&ctx)
        modelBand(&ctx)
        learnerLine(&ctx)
        lanes(&ctx)
        if let note = chart.note, let box = noteBox {
            ChartNote.draw(&ctx, number: note.number, lines: note.lines, target: CGPoint(x: x(note.time), y: bottom),
                           box: box)
        }
    }

    private func text(_ ctx: inout GraphicsContext, _ s: String, size: CGFloat, weight: Font.Weight = .regular,
                      color: Color, at p: CGPoint, anchor: UnitPoint) {
        ctx.draw(ChartText.make(s, size: size, weight: weight, color: color), at: p, anchor: anchor)
    }

    private func grid(_ ctx: inout GraphicsContext) {
        for t in ticks {
            var line = Path()
            line.move(to: CGPoint(x: x(t), y: y(5)))
            line.addLine(to: CGPoint(x: x(t), y: bottom))
            ctx.stroke(line, with: .color(ResultStyle.grid.opacity(0.6)), lineWidth: 1)
        }
        for level in 1...5 {
            let yy = y(Double(level))
            var line = Path()
            line.move(to: CGPoint(x: left, y: yy))
            line.addLine(to: CGPoint(x: right, y: yy))
            ctx.stroke(line, with: .color(level == 1 ? ResultStyle.edge : ResultStyle.grid), lineWidth: 1)
            text(&ctx, "\(level)", size: 11, color: Theme.muted, at: CGPoint(x: left - 6, y: yy), anchor: .trailing)
        }
        text(&ctx, L("高い"), size: 10, color: Theme.muted, at: CGPoint(x: left - 6, y: y(5) - 12), anchor: .trailing)
        text(&ctx, L("低い"), size: 10, color: Theme.muted, at: CGPoint(x: left - 6, y: bottom + 12), anchor: .trailing)
        for (i, t) in ticks.enumerated() {
            let last = i == ticks.count - 1
            let value = String(format: step < 1 ? "%.1f" : "%.0f", t)
            text(&ctx, last ? L("\(value)秒") : value, size: 10.5, color: Theme.muted,
                 at: CGPoint(x: x(t), y: bottom + 12), anchor: last ? .trailing : .center)
        }
    }

    /// Each pause: a grey band over the chart, its seconds at the bottom.
    private func pauseBands(_ ctx: inout GraphicsContext) {
        for pause in pauses {
            let rect = CGRect(x: x(pause.start), y: top, width: max(2, x(pause.end) - x(pause.start)), height: bottom - top)
            ctx.fill(Path(rect), with: .color(ResultStyle.grid))
            let label = ctx.resolve(ChartText.make(L("\(String(format: "%.2f", pause.length))秒"), size: 10.5,
                                                   weight: .bold, color: ResultStyle.text))
            let w = label.measure(in: CGSize(width: 200, height: 30)).width
            let at = CGPoint(x: rect.midX, y: bottom - 9)
            if w + 4 <= rect.width || pause.length >= 0.25 {
                ctx.draw(label, at: at, anchor: .center)
            }
        }
    }

    /// Each comma: a dashed line where it is likely read, 「，」 over it.
    private func commaLines(_ ctx: inout GraphicsContext) {
        for comma in commas {
            let cx = x(comma.time)
            var line = Path()
            line.move(to: CGPoint(x: cx, y: top))
            line.addLine(to: CGPoint(x: cx, y: bottom))
            ctx.stroke(line, with: .color(ResultStyle.accent), style: StrokeStyle(lineWidth: 1.6, dash: [4, 3]))
            text(&ctx, "，", size: 15, weight: .bold, color: ResultStyle.text, at: CGPoint(x: cx + 1, y: top - 12),  // l10n-ignore
                 anchor: .center)
        }
    }

    private func modelBand(_ ctx: inout GraphicsContext) {
        for run in modelRuns {
            let points = run.map { CGPoint(x: x($0.t), y: y($0.level)) }
            ctx.stroke(ProsodyChartView.smooth(points), with: .color(ResultStyle.band),
                       style: StrokeStyle(lineWidth: 12, lineCap: .round, lineJoin: .round))
        }
    }

    private func learnerLine(_ ctx: inout GraphicsContext) {
        let line = chart.reading.mine, n = line.count
        guard n > 1, learnerLength > 0 else { return }
        var run: [CGPoint] = []
        func flush() {
            if run.count > 1 {
                ctx.stroke(ProsodyChartView.smooth(run), with: .color(ResultStyle.you),
                           style: StrokeStyle(lineWidth: 2.6, lineCap: .round, lineJoin: .round))
            }
            run.removeAll()
        }
        for (i, v) in line.enumerated() {
            guard let v else { flush(); continue }
            let t = (Double(i) + 0.5) / Double(n) * learnerLength
            run.append(CGPoint(x: x(t), y: y(v)))
        }
        flush()
    }

    private func laneLabel(_ ctx: inout GraphicsContext, _ name: String, seconds: Double, row: CGFloat) {
        let label = ctx.resolve(ChartText.make(name, size: 11, color: Theme.muted))
        let w = label.measure(in: CGSize(width: 200, height: 30)).width
        ctx.draw(label, at: CGPoint(x: left, y: row - 9), anchor: .leading)
        text(&ctx, L("\(SpeakText.seconds(seconds))秒"), size: 11, weight: .bold, color: Theme.foreground,
             at: CGPoint(x: left + w + 4, y: row - 9), anchor: .leading)
    }

    private func bar(_ ctx: inout GraphicsContext, _ span: ClosedRange<Double>, row: CGFloat, fill: Color) {
        let rect = CGRect(x: x(span.lowerBound), y: row, width: max(4, x(span.upperBound) - x(span.lowerBound)), height: 14)
        ctx.fill(Path(roundedRect: rect, cornerRadius: 7, style: .continuous), with: .color(fill))
    }

    /// The model's speech and the learner's, each on its own time, with their lengths.
    private func lanes(_ ctx: inout GraphicsContext) {
        if let mp = chart.modelProsody, let length = modelLength {
            laneLabel(&ctx, L("手本"), seconds: length, row: laneModel)
            for seg in SentenceResultPlan.segments(mp) {
                bar(&ctx, (seg.lowerBound - mp.start)...(seg.upperBound - mp.start), row: laneModel, fill: ResultStyle.model)
            }
        }
        let p = chart.reading.prosody
        laneLabel(&ctx, L("あなた"), seconds: learnerLength, row: laneYou)
        for seg in SentenceResultPlan.segments(p) {
            bar(&ctx, (seg.lowerBound - p.start)...(seg.upperBound - p.start), row: laneYou, fill: ResultStyle.you)
        }
    }
}
