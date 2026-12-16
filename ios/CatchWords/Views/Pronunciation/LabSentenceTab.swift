import SwiftUI

/// 発音ラボの「文」タブ (2026-12-12, owner: 「どこで区切るとか、息継ぎとか…流暢さをもっと精度を高めたい」): natives read long
/// and short sentences — naturally, and disfluent on purpose — and mark where they broke and breathed; a learner reads
/// them; a native rates the learner's sentences by ear (`LabSentenceStore`). Nothing here is scored for the reader; the
/// numbers go out in the lab's export for the fluency measures to be checked against.
struct LabSentenceTab: View {
    enum Part: Hashable { case native, learner, rate }

    @State private var part: Part = .native
    @State private var store = LabSentenceStore.shared

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Picker("", selection: $part) {
                    Text(L("ネイティブが読む")).tag(Part.native)
                    Text(L("学習者が読む")).tag(Part.learner)
                    Text(L("耳で採点")).tag(Part.rate)
                }
                .pickerStyle(.segmented)
                switch part {
                case .native: LabSentenceReadSection(role: .native, store: store)
                case .learner: LabSentenceReadSection(role: .learner, store: store)
                case .rate: LabSentenceRateSection(store: store)
                }
            }
            .padding(16)
        }
    }
}

// MARK: - Reading

private struct LabSentenceReadSection: View {
    let role: LabSentenceTake.Role
    let store: LabSentenceStore

    @AppStorage("pron.native.speaker") private var nativeCode = "A"
    @AppStorage("pron.native.gender") private var gender = "female"
    @AppStorage("pron.ear.learner") private var learnerCode = "L1"
    @State private var consented: Set<String> = LabConsent.all()
    @State private var style: LabReadStyle = .natural
    @State private var current: String?
    @State private var typed = ""
    @State private var added: [String] = []
    @State private var recorder = VoiceRecorder()
    @State private var player = LabPlayer()
    @State private var samples: [Float] = []
    @State private var measure: LabSentenceMeasure?
    @State private var gaps: [LabGap] = []
    @State private var measuring = false
    @State private var message: String?
    @State private var confirmRemove = false

    private var code: String {
        (role == .native ? nativeCode : learnerCode).trimmingCharacters(in: .whitespaces)
    }
    private var codeValid: Bool { code.range(of: "^[A-Za-z0-9_-]{1,16}$", options: .regularExpression) != nil }
    /// Learners' consent lives under its own key, as in the ear tab.
    private var consentKey: String { role == .native ? code : "learner:\(code)" }
    private var consent: Bool { consented.contains(consentKey) }
    private var readStyle: LabReadStyle { role == .native ? style : .natural }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            personCard
            if codeValid {
                if role == .native { styleCard }
                if let current { readCard(current) }
                sentenceList
            }
        }
        .onDisappear {
            recorder.cancel()
            player.stop()
        }
    }

    // MARK: Cards

    private var personCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(role == .native ? L("話す人") : L("学習者"))
                .scaledFont(size: 15, weight: .bold)
            HStack(spacing: 10) {
                TextField(role == .native ? L("記号（例：A）") : L("記号（例：L1）"),
                          text: role == .native ? $nativeCode : $learnerCode)
                    .textInputAutocapitalization(.characters)
                    .autocorrectionDisabled()
                    .padding(10)
                    .background(Theme.secondary, in: .rect(cornerRadius: 10))
                if role == .native {
                    Picker(L("性別"), selection: $gender) {
                        Text(L("女性")).tag("female")
                        Text(L("男性")).tag("male")
                        Text(L("その他")).tag("other")
                    }
                    .pickerStyle(.menu)
                }
            }
            Text(role == .native ? L("名前は保存しません。記号と、話す人の対応はあなただけが持ってください。")
                 : L("学習者の録音は、ネイティブの手本には決して入りません。"))
                .scaledFont(size: 12)
                .foregroundStyle(Theme.muted)
                .fixedSize(horizontal: false, vertical: true)
            if codeValid {
                Toggle(isOn: Binding(get: { consent }, set: { on in
                    LabConsent.set(on, for: consentKey)
                    consented = LabConsent.all()
                })) {
                    Text(role == .native
                         ? L("この人は、発音の手本と精度の検査のために、声と分析した数値を保存することに同意しています")
                         : L("この学習者は、精度の検査のために、声と分析した数値を保存することに同意しています"))
                        .scaledFont(size: 13, weight: .semibold)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            if role == .learner {
                let mine = store.takes.filter { $0.role == .learner && $0.speaker == code }
                if !mine.isEmpty {
                    HStack {
                        Text(L("この学習者の文の録音：\(mine.count)回"))
                            .scaledFont(size: 13, monospacedDigit: true)
                        Spacer()
                        Button(L("全部消す"), role: .destructive) { confirmRemove = true }
                            .scaledFont(size: 13, weight: .semibold)
                    }
                    .confirmationDialog(L("この学習者の文の録音と採点を全部消しますか？"), isPresented: $confirmRemove,
                                        titleVisibility: .visible) {
                        Button(L("消す"), role: .destructive) { store.removeSpeaker(code, role: .learner) }
                    }
                }
            }
        }
        .coachCard()
    }

    private var styleCard: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(L("どう読むか"))
                .scaledFont(size: 15, weight: .bold)
                .padding(.bottom, 4)
            ForEach(LabReadStyle.allCases) { s in
                Button {
                    style = s
                    clearTake()
                    Haptics.selection()
                } label: {
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        Image(systemName: style == s ? "largecircle.fill.circle" : "circle")
                            .foregroundStyle(style == s ? Theme.primary : Theme.muted)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(Self.title(s))
                                .scaledFont(size: 15, weight: .semibold)
                                .foregroundStyle(s.isOnPurpose ? Theme.destructive : Theme.foreground)
                            Text(Self.detail(s))
                                .scaledFont(size: 12)
                                .foregroundStyle(Theme.muted)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(.vertical, 6)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            Text(L("「わざと」は学習者によくある読み方です。アプリが見抜けるかを確かめます。"))
                .scaledFont(size: 12)
                .foregroundStyle(Theme.muted)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 4)
        }
        .coachCard()
    }

    static func title(_ s: LabReadStyle) -> String {
        switch s {
        case .natural: L("自然に")
        case .careful: L("ていねいに")
        case .verySlow: L("わざと：とてもゆっくり")
        case .oneByOne: L("わざと：1字ずつ切る")
        case .brokenWord: L("わざと：語の途中で切る")
        }
    }

    static func detail(_ s: LabReadStyle) -> String {
        switch s {
        case .natural: L("友だちに話すように、ふだんの速さで")
        case .careful: L("学習者に話すように、少しゆっくり、はっきり")
        case .verySlow: L("自然な読み方の倍くらいの時間をかけて")
        case .oneByOne: L("字と字の間で、毎回切って読む")
        case .brokenWord: L("語の途中で1〜2回、わざと切る")
        }
    }

    private func readCard(_ text: String) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            if role == .native {
                Text(Self.title(readStyle))
                    .scaledFont(size: 13, weight: .bold)
                    .foregroundStyle(readStyle.isOnPurpose ? Theme.destructive : Theme.primaryInk)
            }
            LabSentenceStrip(text: text) { i in
                Text(verbatim: LabSentenceText.units(text)[i].char)
                    .scaledFont(size: 28, weight: .heavy)
                    .foregroundStyle(Theme.foreground)
            } gap: { _ in
                Color.clear.frame(width: 2, height: 1)
            }
            if role == .learner {
                Text(L("手本を聞かずに、ふだんの自分の発音で読んでください。"))
                    .scaledFont(size: 12)
                    .foregroundStyle(Theme.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let measure {
                Text(L("速さ \(String(format: "%.1f", measure.rate)) 音節/秒・文の途中の間 \(measure.pauses.count) 回"))
                    .scaledFont(size: 13, weight: .semibold, monospacedDigit: true)
                    .foregroundStyle(Theme.muted)
                if role == .native, readStyle.marksBreaks, !gaps.isEmpty {
                    breakMarks(text)
                }
            }
            if measuring { ProgressView() }
            if let message {
                Text(message)
                    .scaledFont(size: 13, weight: .semibold)
                    .foregroundStyle(Theme.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: 10) {
                Button { record(text) } label: {
                    Label(recorder.phase == .recording ? L("止める") : (samples.isEmpty ? L("録音する") : L("録り直す")),
                          systemImage: recorder.phase == .recording ? "stop.fill" : "mic.fill")
                        .scaledFont(size: 15, weight: .bold)
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity, minHeight: 48)
                        .background(recorder.phase == .recording ? Theme.destructive : Theme.primary, in: Capsule())
                }
                .buttonStyle(PressableStyle())
                if !samples.isEmpty {
                    Button { player.play(samples: samples) } label: {
                        Image(systemName: "play.fill")
                            .font(.system(size: 16, weight: .bold))
                            .foregroundStyle(Theme.primaryInk)
                            .frame(width: 48, height: 48)
                            .background(Theme.primary.opacity(0.12), in: Circle())
                    }
                    .buttonStyle(PressableStyle())
                    .accessibilityLabel(L("再生"))
                }
                Button { save(text) } label: {
                    Text(L("保存"))
                        .scaledFont(size: 15, weight: .bold)
                        .foregroundStyle(Theme.primaryInk)
                        .frame(maxWidth: .infinity, minHeight: 48)
                        .background(Theme.primary.opacity(0.12), in: Capsule())
                }
                .buttonStyle(PressableStyle())
                .disabled(measure == nil || samples.isEmpty || !consent)
            }
            if !consent {
                Text(L("保存するには、上の同意をオンにしてください"))
                    .scaledFont(size: 12)
                    .foregroundStyle(Theme.destructive)
            }
        }
        .coachCard()
    }

    /// The reader's own breaks and breaths, marked on the spaces between the characters.
    private func breakMarks(_ text: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(L("区切った所・息を吸った所"))
                .scaledFont(size: 14, weight: .bold)
            Text(L("字の間を押すと、1回で「／」（区切った）、2回で「／／」（息を吸った）、3回で消えます。区切らなかったら、そのまま保存してください。"))
                .scaledFont(size: 12)
                .foregroundStyle(Theme.muted)
                .fixedSize(horizontal: false, vertical: true)
            LabSentenceStrip(text: text) { i in
                Text(verbatim: LabSentenceText.units(text)[i].char)
                    .scaledFont(size: 24, weight: .bold)
                    .foregroundStyle(Theme.foreground)
            } gap: { i in
                Button {
                    guard gaps.indices.contains(i) else { return }
                    gaps[i] = gaps[i].next
                    Haptics.selection()
                } label: {
                    LabGapMark(symbol: Self.symbol(gaps.indices.contains(i) ? gaps[i] : .none),
                               color: Theme.primaryInk, height: 34)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(12)
        .background(Theme.inset, in: .rect(cornerRadius: 14))
    }

    static func symbol(_ g: LabGap) -> String? {
        switch g {
        case .none: nil
        case .phrase: "／"
        case .breath: "／／"
        }
    }

    private var sentenceList: some View {
        let short = NativePrompt.sentences.map(\.tones.headword)
        let bundled = Set(LabSentenceText.long + short)
        var own: [String] = []
        for t in added + store.takes.map(\.text) where !bundled.contains(t) && !own.contains(t) { own.append(t) }
        return VStack(alignment: .leading, spacing: 8) {
            group(L("長い文"), LabSentenceText.long)
            group(L("短い文"), short)
            if !own.isEmpty { group(L("自分で入れた文"), own) }
            HStack(spacing: 8) {
                TextField(L("文を入力（30字まで）"), text: $typed)
                    .padding(10)
                    .background(Theme.secondary, in: .rect(cornerRadius: 10))
                    .onSubmit(addTyped)
                Button(action: addTyped) {
                    Image(systemName: "plus")
                        .font(.system(size: 16, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(width: 44, height: 44)
                        .background(Theme.primary, in: Circle())
                }
                .buttonStyle(PressableStyle())
                .disabled(LabSentenceText.characters(LabSentenceText.cleaned(typed)).count < 2)
                .accessibilityLabel(L("文を入力（30字まで）"))
            }
        }
        .coachCard()
    }

    private func group(_ title: String, _ texts: [String]) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(title)
                .scaledFont(size: 15, weight: .bold)
                .padding(.vertical, 6)
            ForEach(texts, id: \.self) { t in
                Button {
                    current = t
                    clearTake()
                } label: {
                    HStack(spacing: 10) {
                        Text(verbatim: t)
                            .scaledFont(size: 16, weight: current == t ? .bold : .regular)
                            .foregroundStyle(current == t ? Theme.primaryInk : Theme.foreground)
                            .multilineTextAlignment(.leading)
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 0)
                        Text(verbatim: count(t))
                            .scaledFont(size: 12, weight: .bold, monospacedDigit: true)
                            .foregroundStyle(Theme.ok)
                    }
                    .padding(.vertical, 8)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                Divider().overlay(Theme.border)
            }
        }
    }

    /// How often this person read the sentence (a native: fluent readings and on-purpose ones apart).
    private func count(_ text: String) -> String {
        let mine = store.takes.filter { $0.role == role && $0.speaker == code && $0.text == text }
        guard !mine.isEmpty else { return "" }
        if role == .learner { return "\(mine.count)" }
        let purpose = mine.filter { $0.style.isOnPurpose }.count
        return L("自然 \(mine.count - purpose)・わざと \(purpose)")
    }

    // MARK: Actions

    private func addTyped() {
        let s = LabSentenceText.cleaned(typed)
        guard LabSentenceText.characters(s).count >= 2 else { return }
        if !added.contains(s) { added.append(s) }
        typed = ""
        current = s
        clearTake()
    }

    private func clearTake() {
        samples = []
        measure = nil
        gaps = []
        message = nil
    }

    private func record(_ text: String) {
        if recorder.phase == .recording {
            recorder.stop()
            return
        }
        player.stop()
        clearTake()
        Task {
            guard await VoiceRecorder.requestPermission() else {
                message = L("マイクの使用が許可されていません。設定でマイクをオンにすると、発音をチェックできます。")
                return
            }
            // A long sentence, read slowly or a character at a time on purpose: longer, and a pause does not end it.
            recorder.maxSeconds = 25
            recorder.silenceToStop = 1.8
            let n = LabSentenceText.characters(text).count
            do {
                try recorder.start { recorded in
                    Task {
                        measuring = true
                        let measured = await Task.detached(priority: .userInitiated) { () -> LabSentenceMeasure? in
                            let frames = PitchTracker.frames(recorded)
                            let pitch = ProsodyAnalyzer.track(frames)
                            return SentenceProsody.measure(frames: frames, pitch: pitch, syllables: n)
                                .map(LabSentenceMeasure.init)
                        }.value
                        measuring = false
                        guard current == text else { return }
                        samples = recorded
                        measure = measured
                        gaps = Array(repeating: .none, count: LabSentenceText.gapCount(text))
                        message = measured == nil
                            ? L("うまく聞き取れませんでした。静かな所で、少し大きな声ではっきり言ってみてください。") : nil
                    }
                }
            } catch {
                message = L("録音を始められませんでした")
            }
        }
    }

    private func save(_ text: String) {
        guard let measure, consent, !samples.isEmpty else { return }
        let take = LabSentenceTake(id: UUID(), at: Date(), role: role, speaker: code,
                                   gender: role == .native ? gender : nil, text: text, style: readStyle,
                                   gaps: role == .native && readStyle.marksBreaks ? gaps : nil, measure: measure)
        store.add(take, samples: samples)
        Haptics.success()
        clearTake()
        message = L("保存しました")
        Task { await LabSentenceRecognition.run(take.id, store: store) }
    }
}

// MARK: - Rating by ear

private struct LabSentenceRateSection: View {
    let store: LabSentenceStore
    @AppStorage("pron.ear.rater") private var rater = "A"

    private var raterCode: String { rater.trimmingCharacters(in: .whitespaces) }

    var body: some View {
        let left = raterCode.isEmpty ? 0 : store.unrated(by: raterCode).count
        let done = store.ratings
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 8) {
                Text(L("ネイティブの耳で文を採点"))
                    .scaledFont(size: 17, weight: .heavy)
                Text(L("学習者が読んだ文を台湾の人が聞いて、通じたか・自然か・速さ・変な所で切れた所・おかしかった字を付けます。採点する人には、アプリの点数を見せません。"))
                    .scaledFont(size: 13)
                    .foregroundStyle(Theme.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .coachCard()
            VStack(alignment: .leading, spacing: 12) {
                Text(L("採点する人（ネイティブ）"))
                    .scaledFont(size: 15, weight: .bold)
                TextField(L("記号（例：A）"), text: $rater)
                    .textInputAutocapitalization(.characters)
                    .autocorrectionDisabled()
                    .padding(10)
                    .background(Theme.secondary, in: .rect(cornerRadius: 10))
                Text(L("名前は保存しません。記号と、話す人の対応はあなただけが持ってください。"))
                    .scaledFont(size: 12)
                    .foregroundStyle(Theme.muted)
                    .fixedSize(horizontal: false, vertical: true)
                NavigationLink {
                    LabSentenceRatingView(rater: raterCode)
                } label: {
                    Text(left > 0 ? L("採点を始める（あと\(left)件）") : L("採点するものはありません"))
                        .scaledFont(size: 15, weight: .bold)
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity, minHeight: 48)
                        .background(left > 0 ? Theme.primary : Theme.muted, in: Capsule())
                }
                .disabled(left == 0)
                if !done.isEmpty {
                    let u = Double(done.map(\.understood).reduce(0, +)) / Double(done.count)
                    let n = Double(done.map(\.natural).reduce(0, +)) / Double(done.count)
                    Text(L("採点した文：\(done.count)件（通じる度の平均 \(String(format: "%.1f", u))・自然さの平均 \(String(format: "%.1f", n))）"))
                        .scaledFont(size: 12, monospacedDigit: true)
                        .foregroundStyle(Theme.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .coachCard()
        }
    }
}

/// A native rates a learner's sentences one by one: how well it was understood, how natural it was, its speed, the
/// characters that sounded wrong and the spaces where a break was odd or missing. No score from the app is shown.
struct LabSentenceRatingView: View {
    let rater: String
    @State private var store = LabSentenceStore.shared
    @State private var player = LabPlayer()
    @State private var queue: [LabSentenceTake] = []
    @State private var skipped: Set<UUID> = []
    @State private var understood: Int?
    @State private var natural: Int?
    @State private var speed: LabSentenceRating.Speed?
    @State private var spots: [LabSentenceRating.Spot] = []
    @State private var gaps: [LabSentenceRating.Gap] = []
    @State private var done = 0

    private var current: LabSentenceTake? { queue.first }
    private var complete: Bool { understood != nil && natural != nil && speed != nil }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if let take = current {
                    Text(L("あと\(queue.count)件・今回\(done)件"))
                        .scaledFont(size: 13, weight: .semibold, monospacedDigit: true)
                        .foregroundStyle(Theme.muted)
                    sentenceCard(take)
                    scale(L("どのくらい通じましたか"), value: $understood, low: L("通じない"), high: L("全部通じる"))
                    scale(L("どのくらい自然でしたか"), value: $natural, low: L("不自然"), high: L("ネイティブのよう"))
                    speedCard
                    HStack(spacing: 10) {
                        Button(L("とばす")) { skip(take) }
                            .scaledFont(size: 15, weight: .semibold)
                            .frame(maxWidth: .infinity, minHeight: 48)
                            .background(Theme.secondary, in: Capsule())
                        Button { submit(take) } label: {
                            Text(L("保存して次へ"))
                                .scaledFont(size: 15, weight: .bold)
                                .foregroundStyle(.white)
                                .frame(maxWidth: .infinity, minHeight: 48)
                                .background(complete ? Theme.primary : Theme.muted, in: Capsule())
                        }
                        .disabled(!complete)
                    }
                    .buttonStyle(PressableStyle())
                } else {
                    VStack(spacing: 10) {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: 44))
                            .foregroundStyle(Theme.ok)
                        Text(L("採点するものはありません"))
                            .scaledFont(size: 16, weight: .bold)
                        if done > 0 {
                            Text(L("今回\(done)件を採点しました。ありがとうございました。"))
                                .scaledFont(size: 13)
                                .foregroundStyle(Theme.muted)
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.top, 40)
                }
            }
            .padding(16)
        }
        .background(Theme.background.ignoresSafeArea())
        .navigationTitle(L("耳で採点"))
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            queue = store.unrated(by: rater)
            begin()
        }
        .onDisappear { player.stop() }
    }

    private func sentenceCard(_ take: LabSentenceTake) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Button { play(take) } label: {
                Label(L("もう一度聞く"), systemImage: "speaker.wave.2.fill")
                    .scaledFont(size: 15, weight: .bold)
                    .foregroundStyle(Theme.primaryInk)
                    .frame(maxWidth: .infinity, minHeight: 46)
                    .background(Theme.primary.opacity(0.12), in: Capsule())
            }
            .buttonStyle(PressableStyle())
            Text(L("おかしかった所"))
                .scaledFont(size: 14, weight: .bold)
            Text(L("字を押すと、1回で「声調」（声調がおかしい）、2回で「音」（子音・母音がおかしい）。字の間を押すと、1回で「×」（ここで切れたのが変）、2回で「／」（ここで区切ると自然）。"))
                .scaledFont(size: 12)
                .foregroundStyle(Theme.muted)
                .fixedSize(horizontal: false, vertical: true)
            LabSentenceStrip(text: take.text) { i in
                let spot = spots.indices.contains(i) ? spots[i] : .none
                Button {
                    guard spots.indices.contains(i) else { return }
                    spots[i] = LabSentenceRating.next(spots[i])
                    Haptics.selection()
                } label: {
                    VStack(spacing: 1) {
                        Text(verbatim: LabSentenceText.units(take.text)[i].char)
                            .scaledFont(size: 26, weight: .heavy)
                            .foregroundStyle(spot == .none ? Theme.foreground : Self.color(spot))
                        Text(Self.caption(spot))
                            .scaledFont(size: 10, weight: .bold)
                            .foregroundStyle(Self.color(spot))
                            .frame(height: 13)
                    }
                    .padding(.horizontal, 2)
                    .background(spot == .none ? Color.clear : Self.color(spot).opacity(0.1), in: .rect(cornerRadius: 6))
                }
                .buttonStyle(.plain)
            } gap: { i in
                let gap = gaps.indices.contains(i) ? gaps[i] : .none
                Button {
                    guard gaps.indices.contains(i) else { return }
                    gaps[i] = LabSentenceRating.next(gaps[i])
                    Haptics.selection()
                } label: {
                    LabGapMark(symbol: gap == .none ? nil : (gap == .odd ? "×" : "／"),
                               color: gap == .odd ? Theme.destructive : Theme.ok, height: 44)
                }
                .buttonStyle(.plain)
            }
        }
        .coachCard()
    }

    static func caption(_ s: LabSentenceRating.Spot) -> String {
        switch s {
        case .none: " "
        case .tone: L("声調")
        case .sound: L("音")
        }
    }

    static func color(_ s: LabSentenceRating.Spot) -> Color {
        switch s {
        case .none: Theme.foreground
        case .tone: Theme.destructive
        case .sound: Theme.primaryInk
        }
    }

    private func scale(_ title: String, value: Binding<Int?>, low: String, high: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .scaledFont(size: 14, weight: .bold)
            HStack(spacing: 8) {
                ForEach(1...5, id: \.self) { n in
                    let on = value.wrappedValue == n
                    Button {
                        value.wrappedValue = n
                        Haptics.selection()
                    } label: {
                        Text(verbatim: "\(n)")
                            .scaledFont(size: 17, weight: .bold, monospacedDigit: true)
                            .foregroundStyle(on ? .white : Theme.foreground)
                            .frame(maxWidth: .infinity, minHeight: 44)
                            .background(on ? Theme.primary : Theme.secondary, in: .rect(cornerRadius: 10))
                    }
                    .buttonStyle(.plain)
                }
            }
            HStack {
                Text(low)
                Spacer()
                Text(high)
            }
            .scaledFont(size: 11)
            .foregroundStyle(Theme.muted)
        }
        .coachCard()
    }

    private var speedCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(L("速さ"))
                .scaledFont(size: 14, weight: .bold)
            HStack(spacing: 8) {
                ForEach([LabSentenceRating.Speed.slow, .fine, .fast], id: \.self) { s in
                    let on = speed == s
                    Button {
                        speed = s
                        Haptics.selection()
                    } label: {
                        Text(s == .slow ? L("遅い") : (s == .fine ? L("ちょうどいい") : L("速い")))
                            .scaledFont(size: 14, weight: .bold)
                            .foregroundStyle(on ? .white : Theme.foreground)
                            .frame(maxWidth: .infinity, minHeight: 44)
                            .background(on ? Theme.primary : Theme.secondary, in: .rect(cornerRadius: 10))
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .coachCard()
    }

    private func begin() {
        understood = nil
        natural = nil
        speed = nil
        guard let take = current else { return }
        spots = Array(repeating: .none, count: take.characters.count)
        gaps = Array(repeating: .none, count: LabSentenceText.gapCount(take.text))
        play(take)
    }

    private func play(_ take: LabSentenceTake) { player.play(url: LabSentenceStore.audioURL(take.id)) }

    private func skip(_ take: LabSentenceTake) {
        skipped.insert(take.id)
        queue = store.unrated(by: rater, skipped: skipped)
        if queue.first?.id == take.id, queue.count == 1 { return }
        begin()
    }

    private func submit(_ take: LabSentenceTake) {
        guard let understood, let natural, let speed else { return }
        store.rate(LabSentenceRating(id: UUID(), takeID: take.id, rater: rater, at: Date(), understood: understood,
                                     natural: natural, speed: speed, spots: spots, gaps: gaps))
        done += 1
        Haptics.success()
        queue = store.unrated(by: rater, skipped: skipped)
        begin()
    }
}

// MARK: - Shared pieces

/// A sentence laid out character by character (each with the punctuation after it), wrapping like text, with a view
/// in each space between two read characters.
private struct LabSentenceStrip<Char: View, Gap: View>: View {
    let text: String
    @ViewBuilder let char: (Int) -> Char
    @ViewBuilder let gap: (Int) -> Gap

    var body: some View {
        let units = LabSentenceText.units(text)
        FlowRow(spacing: 0) {
            ForEach(units.indices, id: \.self) { i in
                HStack(spacing: 0) {
                    char(i)
                    if !units[i].trail.isEmpty {
                        Text(verbatim: units[i].trail)
                            .scaledFont(size: 20, weight: .semibold)
                            .foregroundStyle(Theme.muted)
                    }
                    if i < units.count - 1 { gap(i) }
                }
            }
        }
    }
}

/// The tappable space between two characters: a faint dot when empty, else its mark.
private struct LabGapMark: View {
    let symbol: String?
    let color: Color
    let height: CGFloat

    var body: some View {
        ZStack {
            if let symbol {
                Text(verbatim: symbol)
                    .scaledFont(size: 16, weight: .heavy)
                    .foregroundStyle(color)
                    .padding(.horizontal, 3)
                    .background(color.opacity(0.12), in: .rect(cornerRadius: 6))
            } else {
                Circle()
                    .fill(Theme.border)
                    .frame(width: 5, height: 5)
            }
        }
        .frame(minWidth: 22, minHeight: height)
        .contentShape(Rectangle())
    }
}
