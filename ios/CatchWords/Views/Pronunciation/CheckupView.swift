import SwiftUI

/// 「発音の健康診断」 (`PronunciationCheckup`, the redesign's 4th feature, 2026-12-08): about three minutes — 聞く (12
/// one-syllable words in the AI voice, the tone picked from four), 言う (eight words and the two changes read aloud
/// without a model), 覚えている (up to five of the learner's words, a tone picked for every syllable) — and the result as
/// a colour map (look A of the proposal: four tones × three ways, the changes under them), the first practice to do and
/// what moved since the last check.
///
/// No answer is marked during the check (it measures; the practices teach). Nothing of the voice is kept: the judge
/// reads each try on the phone and only the chances are kept in the result (`CheckupRecords`).
///
/// Opened from the daily practice page (`CheckupCard`: at the top the first time and once a month) and from 設定 ›
/// 開発者 while the pronunciation work is not yet in the app.
struct CheckupView: View {
    /// For the app's previews, without sound or microphone: a result (shown as the end), or one question.
    var preview: Preview? = nil

    enum Preview {
        case result(PronunciationCheckup.Result, previous: PronunciationCheckup.Result?)
        case item(PronunciationCheckup.Item, index: Int, of: Int)
    }

    @Environment(\.dismiss) private var dismiss
    @Environment(DexStore.self) private var dex: DexStore?
    @State private var phase: Phase = .intro
    @State private var items: [PronunciationCheckup.Item] = []
    @State private var index = 0
    @State private var result = PronunciationCheckup.Result(at: Date())
    @State private var previous: PronunciationCheckup.Result?
    /// 覚えている: the syllables' picked tones of the current word.
    @State private var picks: [Int: Int] = [:]
    /// 聞く: the tone picked for the current word (it moves on a moment later).
    @State private var picked: Int?
    @State private var audio: [String: Data] = [:]
    @State private var loading = false
    @State private var player = LabPlayer()
    @State private var recorder = VoiceRecorder()
    @State private var range: SpeakerRange? = LearnerVoiceRange.current
    @State private var judging = false
    /// Tries on the current read word that could not be read (or, for a change, were unclear).
    @State private var misses = 0
    @State private var micProblem: String?
    /// A read word was heard: a short 「聞き取りました」 before the next one.
    @State private var heardIt = false
    /// The learner's words whose tones they did not know in this check (覚えている), for 声調の記憶 at once.
    @State private var missedWords: [String] = []
    @State private var sheet: Practice?

    enum Phase { case intro, running, result }

    /// The practice opened from the result.
    enum Practice: Identifiable {
        case listening(Int, Int)
        case saying(ToneSayDrill.Target, WordTones?, Int)
        case rule(ToneRuleDrill.Rule)
        case memory([ReviewSpeak.Source])

        var id: String {
            switch self {
            case .listening(let a, let b): "listening-\(a)-\(b)"
            case .saying(let t, _, _): "saying-\(t.tone)-\(t.neighbour ?? 0)-\(t.before)"
            case .rule(let r): "rule-\(r.rawValue)"
            case .memory: "memory"
            }
        }
    }

    /// Tries a read word gets before it is left out (a try the phone could not read, or an unclear change).
    static let triesPerWord = 3
    /// The pause after an answer before the next question (the pick shows, then moves on).
    static let answerPause = 0.45

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    switch phase {
                    case .intro: intro
                    case .running:
                        if items.indices.contains(index) { question(items[index]) }
                    case .result: resultView
                    }
                }
                .padding(16)
            }
            .background(Theme.background.ignoresSafeArea())
            .navigationTitle(L("発音の健康診断"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button(L("閉じる")) { dismiss() }
                }
            }
            .onDisappear {
                recorder.cancel()
                player.stop()
            }
        }
        .task {
            switch preview {
            case .result(let r, let p)?:
                result = r
                previous = p
                phase = .result
            case .item(let item, let i, let n)?:
                items = Array(repeating: item, count: n)
                index = i
                phase = .running
            case nil:
                previous = CheckupRecords.latest
            }
        }
        .sheet(item: $sheet) { practice in
            practiceView(practice)
        }
    }

    // MARK: - Before

    private var intro: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 8) {
                Text(L("4つの声調を、3つの面から測ります"))
                    .scaledFont(size: 22, weight: .heavy)
                    .foregroundStyle(Theme.foreground)
                    .fixedSize(horizontal: false, vertical: true)
                Text(L("約3分。結果から、最初にやると一番効く練習を選びます。途中で答え合わせはしません。"))
                    .scaledFont(size: 14)
                    .foregroundStyle(Theme.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            VStack(spacing: 10) {
                partRow(1, icon: "ear", title: L("聞く"), detail: L("1音節の語を聞いて、4つの声調から選びます（12問）"))
                partRow(2, icon: "mic", title: L("言う"), detail: L("手本を聞かずに、語を読み上げます（10語）"))
                partRow(3, icon: "brain.head.profile", title: L("覚えている"), detail: L("自分の単語の声調を、音節ごとに選びます（5語まで）"))
            }
            Text(L("声は端末の中で測るだけで、残しません。"))
                .scaledFont(size: 12)
                .foregroundStyle(Theme.muted)
                .fixedSize(horizontal: false, vertical: true)
            Button(action: begin) {
                Text(L("始める"))
                    .scaledFont(size: 16, weight: .bold)
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity, minHeight: 50)
                    .background(Theme.primary, in: Capsule())
            }
            .buttonStyle(PressableStyle())
            .accessibilityIdentifier("checkup.begin")
            if previous != nil {
                Button {
                    if let previous { result = previous }
                    previous = CheckupRecords.all.dropLast().last
                    phase = .result
                } label: {
                    Text(L("前回の結果を見る"))
                        .scaledFont(size: 14, weight: .bold)
                        .foregroundStyle(Theme.primaryInk)
                        .frame(maxWidth: .infinity, minHeight: 44)
                }
                .accessibilityIdentifier("checkup.last")
            }
        }
        .coachCard()
    }

    private func partRow(_ n: Int, icon: String, title: String, detail: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            ZStack {
                Circle().fill(Theme.primary.opacity(0.12))
                Image(systemName: icon)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Theme.primaryInk)
            }
            .frame(width: 36, height: 36)
            .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: "\(n). \(title)")
                    .scaledFont(size: 15, weight: .bold)
                    .foregroundStyle(Theme.foreground)
                Text(detail)
                    .scaledFont(size: 13)
                    .foregroundStyle(Theme.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
    }

    // MARK: - One question

    private func question(_ item: PronunciationCheckup.Item) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            header(item)
            switch item.kind {
            case .listen(_, let played, let choices):
                listenView(item, played: played, choices: choices)
            case .say(let word):
                readView(item, word: word, change: nil)
            case .change(let word, let rule, let k):
                readView(item, word: word, change: (rule: rule, syllable: k))
            case .recall(let word):
                recallView(item, word: word)
            }
        }
    }

    /// The part's name, where in the whole check, and the bar.
    private func header(_ item: PronunciationCheckup.Item) -> some View {
        let part: String
        switch item.facet {
        case .listen: part = L("1. 聞く")
        case .say: part = L("2. 言う")
        case .recall: part = L("3. 覚えている")
        }
        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(part)
                    .scaledFont(size: 14, weight: .bold)
                    .foregroundStyle(Theme.primaryInk)
                Spacer()
                Text(verbatim: "\(index + 1) / \(items.count)")
                    .scaledFont(size: 14, weight: .bold, monospacedDigit: true)
                    .foregroundStyle(Theme.muted)
            }
            ProgressView(value: Double(index), total: Double(max(1, items.count)))
                .tint(Theme.primary)
        }
    }

    // MARK: 聞く

    private func listenView(_ item: PronunciationCheckup.Item, played: ListeningDrill.Choice,
                            choices: [ListeningDrill.Choice]) -> some View {
        VStack(spacing: 16) {
            Button { Task { await play(item, played) } } label: {
                ZStack {
                    Circle().fill(Theme.primary)
                    if loading {
                        ProgressView().tint(.white)
                    } else {
                        Image(systemName: "speaker.wave.2.fill")
                            .font(.system(size: 34, weight: .semibold))
                            .foregroundStyle(.white)
                    }
                }
                .frame(width: 96, height: 96)
                .shadow(color: Theme.primary.opacity(0.3), radius: 10, y: 4)
            }
            .buttonStyle(PressableStyle(scale: 0.92))
            .accessibilityLabel(L("もう一度聞く"))
            .accessibilityIdentifier("checkup.play")
            Text(L("聞こえたのはどれ？"))
                .scaledFont(size: 14, weight: .semibold)
                .foregroundStyle(Theme.muted)
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)], spacing: 12) {
                ForEach(choices, id: \.self) { c in
                    listenChoice(item, played: played, choice: c)
                }
            }
        }
        .frame(maxWidth: .infinity)
        .task(id: item.id) { await play(item, played) }
    }

    private func listenChoice(_ item: PronunciationCheckup.Item, played: ListeningDrill.Choice,
                              choice c: ListeningDrill.Choice) -> some View {
        let tone = c.tones.first ?? 0
        let isPicked = picked == tone
        return Button {
            pickListen(played: played, tone: tone)
        } label: {
            VStack(spacing: 6) {
                ZhuyinWordView(headword: c.text, zhuyin: c.zhuyin, size: 28, weight: .heavy, pinyin: c.pinyin,
                               language: "zh-TW")
                ToneGlyph(tone: tone)
                    .stroke(isPicked ? Theme.primary : Theme.primaryInk,
                            style: StrokeStyle(lineWidth: 3, lineCap: .round, lineJoin: .round))
                    .frame(width: 40, height: 24)
                    .accessibilityHidden(true)
                Text(ToneLabel.name(tone))
                    .scaledFont(size: 13, weight: .bold)
                    .foregroundStyle(Theme.primaryInk)
            }
            .frame(maxWidth: .infinity, minHeight: 112)
            .padding(.vertical, 6)
            .background(isPicked ? Theme.primary.opacity(0.12) : Theme.card, in: .rect(cornerRadius: 18, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous)
                .stroke(isPicked ? Theme.primary : Theme.border, lineWidth: isPicked ? 2.5 : 1))
        }
        .buttonStyle(PressableStyle())
        .disabled(picked != nil || (preview == nil && audio[item.id] == nil))
        .accessibilityIdentifier("checkup.tone.\(tone)")
    }

    // MARK: 言う

    /// A word to read: pinyin over each character as the dictionary writes it (for a change, the character's own
    /// tone — the learner makes the change), no model before the try.
    private func readView(_ item: PronunciationCheckup.Item, word: WordTones,
                          change: (rule: ToneRuleDrill.Rule, syllable: Int)?) -> some View {
        VStack(spacing: 14) {
            Text(L("手本はありません。見て、そのまま読んでください。"))
                .scaledFont(size: 14, weight: .semibold)
                .foregroundStyle(Theme.muted)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            HStack(alignment: .top, spacing: 16) {
                ForEach(Array(word.syllables.enumerated()), id: \.offset) { _, s in
                    VStack(spacing: 4) {
                        Text(verbatim: s.pinyin.isEmpty ? " " : s.pinyin)
                            .scaledFont(size: 16, weight: .semibold)
                            .foregroundStyle(Theme.primaryInk)
                        Text(verbatim: s.char)
                            .scaledFont(size: 46, weight: .heavy)
                            .foregroundStyle(Theme.foreground)
                    }
                }
            }
            .accessibilityElement(children: .combine)
            .padding(.vertical, 8)
            if range == nil, preview == nil {
                VoiceRangeCard(recorder: recorder, hasRange: false) { measured in
                    LearnerVoiceRange.save(measured)
                    range = measured
                } onCancel: {}
            } else {
                micButton(item, word: word, change: change)
                readStatus
                Button {
                    next()
                } label: {
                    Text(L("今は声を出せない（飛ばす）"))
                        .scaledFont(size: 13, weight: .semibold)
                        .foregroundStyle(Theme.muted)
                        .frame(minHeight: 40)
                }
                .disabled(judging || recorder.phase == .recording)
                .accessibilityIdentifier("checkup.skip")
            }
        }
        .frame(maxWidth: .infinity)
    }

    private func micButton(_ item: PronunciationCheckup.Item, word: WordTones,
                           change: (rule: ToneRuleDrill.Rule, syllable: Int)?) -> some View {
        Button {
            toggleMic(item, word: word, change: change)
        } label: {
            ZStack {
                Circle().fill(recorder.phase == .recording ? Theme.destructive : Theme.primary)
                if judging {
                    ProgressView().tint(.white)
                } else {
                    Image(systemName: recorder.phase == .recording ? "stop.fill" : "mic.fill")
                        .font(.system(size: 30, weight: .semibold))
                        .foregroundStyle(.white)
                }
            }
            .frame(width: 84, height: 84)
            .shadow(color: Theme.primary.opacity(0.3), radius: 10, y: 4)
        }
        .buttonStyle(PressableStyle(scale: 0.92))
        .disabled(judging || heardIt || preview != nil)
        .accessibilityLabel(recorder.phase == .recording ? L("止める") : L("話す"))
        .accessibilityIdentifier("checkup.mic")
    }

    private var readStatus: some View {
        let text: String
        if let micProblem {
            text = micProblem
        } else if heardIt {
            text = L("聞き取りました")
        } else if judging {
            text = L("聞き取っています…")
        } else if recorder.phase == .recording {
            text = L("言い終わると自動で止まります")
        } else {
            text = L("マイクを押して、1回読んでください")
        }
        return Text(text)
            .scaledFont(size: 14, weight: micProblem == nil ? .regular : .semibold)
            .foregroundStyle(micProblem == nil ? (heardIt ? Theme.ok : Theme.muted) : Theme.destructive)
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity)
    }

    // MARK: 覚えている

    private func recallView(_ item: PronunciationCheckup.Item, word: WordTones) -> some View {
        let all = word.syllables.indices.allSatisfy { picks[$0] != nil }
        return VStack(alignment: .leading, spacing: 12) {
            Text(L("この語の声調は？ 音節ごとに選んでください。"))
                .scaledFont(size: 14, weight: .semibold)
                .foregroundStyle(Theme.muted)
                .fixedSize(horizontal: false, vertical: true)
            ForEach(Array(word.syllables.enumerated()), id: \.offset) { k, s in
                HStack(spacing: 6) {
                    Text(verbatim: s.char)
                        .scaledFont(size: 28, weight: .heavy)
                        .foregroundStyle(Theme.foreground)
                        .frame(width: 52)
                    ForEach(1...5, id: \.self) { tone in
                        recallChoice(k, tone)
                    }
                }
            }
            Button {
                answerRecall(word)
            } label: {
                Text(index + 1 < items.count ? L("次へ") : L("結果を見る"))
                    .scaledFont(size: 15, weight: .bold)
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity, minHeight: 48)
                    .background(Theme.primary.opacity(all ? 1 : 0.35), in: Capsule())
            }
            .buttonStyle(PressableStyle())
            .disabled(!all)
            .accessibilityIdentifier("checkup.recall.next")
        }
        .coachCard()
    }

    private func recallChoice(_ k: Int, _ tone: Int) -> some View {
        let isPicked = picks[k] == tone
        return Button {
            picks[k] = tone
            Haptics.selection()
        } label: {
            VStack(spacing: 3) {
                if tone == 5 {
                    Circle()
                        .fill(Theme.primaryInk)
                        .frame(width: 6, height: 6)
                        .frame(width: 26, height: 18)
                } else {
                    ToneGlyph(tone: tone)
                        .stroke(Theme.primaryInk, style: StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round))
                        .frame(width: 26, height: 18)
                }
                Text(verbatim: tone == 5 ? "·" : "\(tone)")
                    .scaledFont(size: 11, weight: .heavy, monospacedDigit: true)
                    .foregroundStyle(Theme.primaryInk)
            }
            .frame(maxWidth: .infinity, minHeight: 50)
            .background(Theme.primary.opacity(isPicked ? 0.2 : 0.06), in: .rect(cornerRadius: 12, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(Theme.primary.opacity(isPicked ? 0.9 : 0), lineWidth: 1.5))
        }
        .buttonStyle(PressableStyle(scale: 0.94))
        .accessibilityLabel(ToneLabel.name(tone))
        .accessibilityIdentifier("checkup.recall.\(k).\(tone)")
    }

    // MARK: - The result (look A: the colour map)

    private var resultView: some View {
        let step = PronunciationCheckup.firstStep(result)
        let moved = previous.map { PronunciationCheckup.change(from: $0, to: result) } ?? [:]
        return VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 4) {
                Text(Self.headline(step))
                    .scaledFont(size: 24, weight: .heavy)
                    .foregroundStyle(Theme.foreground)
                    .fixedSize(horizontal: false, vertical: true)
                Text(result.at.formatted(.dateTime.year().month().day()))
                    .scaledFont(size: 12)
                    .foregroundStyle(Theme.muted)
            }
            CheckupMap(result: result, moved: moved)
            stepCard(step)
            sinceRow(moved)
        }
        .accessibilityIdentifier("checkup.result")
    }

    static func headline(_ step: PronunciationCheckup.Step) -> String {
        switch step {
        case .listening(let a, let b): L("\(ToneLabel.name(a))と\(ToneLabel.name(b))の聞き分けから始めましょう")
        case .saying(let t): L("\(ToneLabel.name(t.tone))の言い方から始めましょう")
        case .rule: L("変調から始めましょう")
        case .memory: L("単語の声調の覚え直しから始めましょう")
        case .keepGoing: L("どの声調もよく言えています")
        }
    }

    private func stepCard(_ step: PronunciationCheckup.Step) -> some View {
        let title: String
        let detail: String
        let button: String?
        switch step {
        case .listening(let a, let b):
            title = L("最初にやること：\(ToneLabel.name(a))と\(ToneLabel.name(b))の聞き分け")
            detail = L("聞き分けられていない声調は、言う時も混ざります。耳から直すと、言う方も良くなります。")
            button = L("練習を始める（10問・約1分）")
        case .saying(let t):
            title = L("最初にやること：\(ToneLabel.name(t.tone))の声の動かし方")
            detail = L("聞き分けはできています。手本のすぐ後にまねて、声の動かし方を直します。")
            button = L("練習を始める（6語・約1分）")
        case .rule(let rule):
            title = L("最初にやること：\(ToneRuleText.name(rule))")
            detail = L("辞書の声調のまま言っていました。この語の中で何声で言うかを練習します。")
            button = L("練習を始める（8問・約1分）")
        case .memory:
            title = L("最初にやること：声調の記憶")
            detail = L("自分の単語に、声調を覚え違えている語があります。間違えた語から、もう一度答えます。")
            button = missedSources.isEmpty ? nil : L("練習を始める")
        case .keepGoing:
            title = L("このまま毎日の練習を続けましょう")
            detail = L("来月の健康診断で、もう一度比べます。")
            button = nil
        }
        return VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .scaledFont(size: 16, weight: .heavy)
                .foregroundStyle(Theme.foreground)
                .fixedSize(horizontal: false, vertical: true)
            Text(detail)
                .scaledFont(size: 13)
                .foregroundStyle(Theme.muted)
                .fixedSize(horizontal: false, vertical: true)
            if let button {
                Button {
                    open(step)
                } label: {
                    Text(button)
                        .scaledFont(size: 15, weight: .bold)
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity, minHeight: 48)
                        .background(Theme.primary, in: Capsule())
                }
                .buttonStyle(PressableStyle())
                .disabled(preview != nil)
                .accessibilityIdentifier("checkup.practice")
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.card, in: .rect(cornerRadius: 24, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 24, style: .continuous).stroke(Theme.primary, lineWidth: 1.5))
    }

    /// Since the last check: cells better and worse, and the date of the next one.
    private func sinceRow(_ moved: [String: Int]) -> some View {
        let up = moved.values.filter { $0 > 0 }.count
        let down = moved.values.filter { $0 < 0 }.count
        let nextAt = result.at.addingTimeInterval(PronunciationCheckup.interval)
        return HStack(spacing: 12) {
            if previous != nil {
                Label(L("\(up) マス良くなった"), systemImage: "arrow.up")
                    .foregroundStyle(up > 0 ? Theme.ok : Theme.muted)
                Label(L("\(down) マス下がった"), systemImage: "arrow.down")
                    .foregroundStyle(down > 0 ? Theme.destructive : Theme.muted)
            }
            Spacer(minLength: 0)
            Text(L("次は\(nextAt.formatted(.dateTime.month().day()))"))
                .foregroundStyle(Theme.muted)
        }
        .scaledFont(size: 12, weight: .semibold)
        .labelStyle(.titleAndIcon)
        .padding(.horizontal, 4)
    }

    // MARK: - Practices

    @ViewBuilder
    private func practiceView(_ p: Practice) -> some View {
        switch p {
        case .listening(let a, let b): TonePairDrillView(pair: (a, b))
        case .saying(let t, let word, let k): ToneSayDrillView(target: t, first: word.map { (word: $0, syllable: k) })
        case .rule(let rule): ToneRuleDrillView(rule: rule)
        case .memory(let words):
            NavigationStack {
                ScrollView {
                    ToneRecallCard(words: words).padding(16)
                }
                .background(Theme.background.ignoresSafeArea())
                .navigationTitle(L("声調の記憶"))
                .navigationBarTitleDisplayMode(.inline)
            }
        }
    }

    /// The learner's words they did not know the tones of, as the recall card takes them.
    private var missedSources: [ReviewSpeak.Source] {
        guard let dex else { return [] }
        let all = ReviewSpeakView.sources(dex)
        return missedWords.compactMap { h in all.first { $0.headword == h } }
    }

    private func open(_ step: PronunciationCheckup.Step) {
        switch step {
        case .listening(let a, let b): sheet = .listening(a, b)
        case .saying(let t):
            // the read word that came out worst for this tone: the practice's first and last word
            let worst = result.said.filter { $0.tone == t.tone }.min { $0.wanted < $1.wanted }
            let word = worst.flatMap { w in PronunciationCheckup.sayWords.first { $0.headword == w.headword } }
            let k = word.flatMap { w in ToneSandhi.surface(w).firstIndex { $0.said == t.tone && $0.change == nil } } ?? 0
            sheet = .saying(t, word, k)
        case .rule(let rule): sheet = .rule(rule)
        case .memory: sheet = .memory(missedSources)
        case .keepGoing: break
        }
    }

    // MARK: - Actions

    private func begin() {
        let sources = dex.map { ReviewSpeakView.sources($0) } ?? []
        let own = sources.compactMap { WordTones.make(headword: $0.headword, zhuyin: $0.zhuyin, pinyin: $0.pinyin) }
        var rng = SystemRandomNumberGenerator()
        items = PronunciationCheckup.plan(ownWords: own, using: &rng)
        result = PronunciationCheckup.Result(at: Date())
        previous = CheckupRecords.latest
        missedWords = []
        index = 0
        clearItem()
        phase = .running
    }

    private func clearItem() {
        picks = [:]
        picked = nil
        misses = 0
        micProblem = nil
        heardIt = false
        judging = false
    }

    private func next() {
        recorder.cancel()
        player.stop()
        clearItem()
        if index + 1 < items.count {
            withAnimation(.easeOut(duration: 0.2)) { index += 1 }
        } else {
            finish()
        }
    }

    private func finish() {
        result.at = Date()
        if preview == nil { CheckupRecords.add(result) }
        Haptics.success()
        withAnimation(.easeOut(duration: 0.25)) { phase = .result }
    }

    private func isCurrent(_ item: PronunciationCheckup.Item) -> Bool {
        items.indices.contains(index) && items[index].id == item.id
    }

    private func pickListen(played: ListeningDrill.Choice, tone: Int) {
        guard picked == nil, let at = items[safe: index] else { return }
        picked = tone
        result.listened(played: played.tones.first ?? 0, picked: tone)
        Haptics.selection()
        Task {
            try? await Task.sleep(for: .seconds(Self.answerPause))
            guard isCurrent(at) else { return }
            next()
        }
    }

    private func answerRecall(_ word: WordTones) {
        let picked = word.syllables.indices.map { picks[$0] ?? 0 }
        guard picked.allSatisfy({ $0 > 0 }) else { return }
        result.recalled(word, picked: picked)
        let right = ToneMemory.isRight(picked, word: word)
        if preview == nil { ToneMemoryRecords.answer(word.headword, right: right) }
        if !right { missedWords.append(word.headword) }
        Haptics.selection()
        next()
    }

    /// The played word in the AI voice; a word whose voice cannot be made is left out of the check.
    private func play(_ item: PronunciationCheckup.Item, _ c: ListeningDrill.Choice) async {
        guard preview == nil else { return }
        if audio[item.id] == nil {
            loading = true
            let data = await SoundService.shared.pronunciationAudio(for: c.text)
            loading = false
            guard isCurrent(item) else { return }
            guard let data else {
                next()
                return
            }
            audio[item.id] = data
        }
        if let data = audio[item.id] { player.play(data: data) }
    }

    private func toggleMic(_ item: PronunciationCheckup.Item, word: WordTones,
                           change: (rule: ToneRuleDrill.Rule, syllable: Int)?) {
        if recorder.phase == .recording {
            recorder.stop()
            return
        }
        player.stop()
        micProblem = nil
        Task {
            guard await VoiceRecorder.requestPermission() else {
                micProblem = L("マイクの使用が許可されていません。設定でマイクをオンにすると、発音をチェックできます。")
                return
            }
            do {
                try recorder.start { samples in hear(samples, item, word: word, change: change) }
            } catch {
                micProblem = L("うまく聞き取れませんでした。静かな所で、少し大きな声ではっきり言ってみてください。")
            }
        }
    }

    /// Reads the try on the phone (nothing is kept or sent): the tone judge's chance for every syllable natives say in
    /// its own tone, or for a change, whether it was made. A try that cannot be read is asked again, up to
    /// `triesPerWord`; so is an unclear change.
    private func hear(_ samples: [Float], _ item: PronunciationCheckup.Item, word: WordTones,
                      change: (rule: ToneRuleDrill.Rule, syllable: Int)?) {
        guard let range, let judge = ToneJudge.shared else {
            missed(item)
            return
        }
        let count = word.syllables.count
        judging = true
        Task {
            let measured = await Task.detached(priority: .userInitiated) {
                ProsodyAnalyzer.analyzeWithTrace(samples, syllables: count)
            }.value
            judging = false
            if let measured { LearnerVoiceRange.heard(measured.take) }
            guard isCurrent(item) else { return }
            let take = measured.map { NormalizedSyllable.make($0.take, range: range) } ?? []
            let judged = take.count == count ? judge.judge(take, word: word) : []
            guard judged.count == count else {
                missed(item)
                return
            }
            if let change {
                guard let ask = ToneRuleDrill.asks(word, rule: change.rule).first(where: { $0.syllable == change.syllable }) else {
                    heard(item)
                    return
                }
                let spoken = ToneRuleDrill.spoken(judged[change.syllable], ask: ask,
                                                  own: ToneRuleDrill.ownTone(word, change.syllable), rule: change.rule)
                if spoken == .unclear {
                    missed(item, unclear: true)
                    return
                }
                result.changed(change.rule, spoken)
            } else {
                result.read(word, judged: judged)
            }
            heard(item)
        }
    }

    /// A try read: 「聞き取りました」, then the next word.
    private func heard(_ item: PronunciationCheckup.Item) {
        heardIt = true
        Haptics.selection()
        Task {
            try? await Task.sleep(for: .seconds(Self.answerPause + 0.2))
            guard isCurrent(item) else { return }
            next()
        }
    }

    /// A try not read (or an unclear change): ask again, or leave the word out after `triesPerWord`.
    private func missed(_ item: PronunciationCheckup.Item, unclear: Bool = false) {
        misses += 1
        Haptics.warning()
        if misses >= Self.triesPerWord {
            next()
            return
        }
        micProblem = unclear ? L("もう一度、少しはっきり読んでください")
                             : L("うまく聞き取れませんでした。静かな所で、少し大きな声ではっきり言ってみてください。")
    }
}

/// The colour map (look A): the four tones down, 聞く・言う・覚えている across, the two changes under them, a mark on
/// the cells that moved since the last check, and the legend.
struct CheckupMap: View {
    let result: PronunciationCheckup.Result
    /// `PronunciationCheckup.change`: +1 better, −1 worse, per cell.
    var moved: [String: Int] = [:]

    private let facets: [PronunciationCheckup.Facet] = [.listen, .say, .recall]

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(L("4つの声調 × 3つの面"))
                .scaledFont(size: 12, weight: .semibold)
                .foregroundStyle(Theme.muted)
            Grid(horizontalSpacing: 6, verticalSpacing: 6) {
                GridRow {
                    Color.clear.frame(width: 1, height: 1)
                    ForEach(facets, id: \.self) { f in
                        Text(Self.facetName(f))
                            .scaledFont(size: 11, weight: .bold)
                            .foregroundStyle(Theme.muted)
                            .frame(maxWidth: .infinity)
                    }
                }
                ForEach(1...4, id: \.self) { tone in
                    GridRow {
                        HStack(spacing: 6) {
                            ToneGlyph(tone: tone)
                                .stroke(Theme.primaryInk, style: StrokeStyle(lineWidth: 2.4, lineCap: .round, lineJoin: .round))
                                .frame(width: 24, height: 16)
                                .accessibilityHidden(true)
                            Text(ToneLabel.name(tone))
                                .scaledFont(size: 13, weight: .bold)
                                .foregroundStyle(Theme.foreground)
                                .lineLimit(1)
                                .fixedSize()
                        }
                        .gridColumnAlignment(.leading)
                        ForEach(facets, id: \.self) { f in
                            cell(result.grade(f, tone), moved: moved["\(f.rawValue)-\(tone)"],
                                 label: "\(ToneLabel.name(tone)) \(Self.facetName(f))")
                        }
                    }
                }
            }
            Divider().padding(.vertical, 2)
            HStack(spacing: 6) {
                Text(L("変調"))
                    .scaledFont(size: 13, weight: .bold)
                    .foregroundStyle(Theme.foreground)
                    .fixedSize()
                    .padding(.trailing, 4)
                ForEach(PronunciationCheckup.changeList.indices, id: \.self) { i in
                    let c = PronunciationCheckup.changeList[i]
                    VStack(spacing: 3) {
                        cell(result.grade(c.rule), moved: moved["change-\(c.rule.rawValue)"], label: c.text)
                        Text(verbatim: c.text)
                            .scaledFont(size: 13, weight: .bold)
                            .foregroundStyle(Theme.foreground)
                    }
                }
            }
            legend
        }
        .coachCard()
    }

    private func cell(_ grade: PronunciationCheckup.Grade?, moved: Int?, label: String) -> some View {
        let (fill, ink) = Self.colours(grade)
        return HStack(spacing: 2) {
            Text(Self.gradeName(grade))
                .scaledFont(size: 12, weight: .bold)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
            if let moved {
                Image(systemName: moved > 0 ? "arrow.up" : "arrow.down")
                    .font(.system(size: 9, weight: .heavy))
                    .accessibilityHidden(true)
            }
        }
        .foregroundStyle(ink)
        .frame(maxWidth: .infinity, minHeight: 34)
        .background(fill, in: .rect(cornerRadius: 9, style: .continuous))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(label): \(Self.gradeName(grade))")
    }

    private var legend: some View {
        HStack(spacing: 10) {
            ForEach([PronunciationCheckup.Grade.good, .almost, .weak], id: \.self) { g in
                swatch(Self.colours(g).fill, Self.gradeName(g))
            }
            swatch(Self.colours(nil).fill, L("測っていない"))
        }
    }

    private func swatch(_ colour: Color, _ text: String) -> some View {
        HStack(spacing: 4) {
            RoundedRectangle(cornerRadius: 3).fill(colour).frame(width: 11, height: 11)
            Text(text).scaledFont(size: 11).foregroundStyle(Theme.muted).lineLimit(1)
        }
    }

    static func facetName(_ f: PronunciationCheckup.Facet) -> String {
        switch f {
        case .listen: L("聞く")
        case .say: L("言う")
        case .recall: L("覚えている")
        }
    }

    static func gradeName(_ g: PronunciationCheckup.Grade?) -> String {
        switch g {
        case .good?: L("できる")
        case .almost?: L("もう少し")
        case .weak?: L("苦手")
        case nil: "–"
        }
    }

    /// The cell's ground and ink: soft grounds so the twelve cells read as a map, the ink dark enough on each.
    static func colours(_ g: PronunciationCheckup.Grade?) -> (fill: Color, ink: Color) {
        switch g {
        case .good?: (Color(light: 0xDCF3E3, dark: 0x0F3A22), Color(light: 0x13753A, dark: 0x6FE3A0))
        case .almost?: (Color(light: 0xFFF0CF, dark: 0x3D2E0A), Color(light: 0x8A5300, dark: 0xFFCF6E))
        case .weak?: (Color(light: 0xFFD9D3, dark: 0x45161A), Color(light: 0xB42318, dark: 0xFF8C85))
        case nil: (Theme.secondary, Theme.muted)
        }
    }
}

/// On the daily practice page: the health check — at the top, inviting, the first time and once a month; otherwise a
/// short row with the last check's date and the way back into its result.
struct CheckupCard: View {
    let due: Bool
    var latest: PronunciationCheckup.Result?
    /// After the check closes (the page reads the records again).
    var onDone: () -> Void = {}

    @State private var open = false

    var body: some View {
        Group {
            if due {
                VStack(alignment: .leading, spacing: 12) {
                    Label(L("発音の健康診断"), systemImage: "stethoscope")
                        .scaledFont(size: 15, weight: .bold)
                        .foregroundStyle(Theme.foreground)
                    Text(latest == nil ? L("まず約3分で、4つの声調を「聞く・言う・覚えている」の3つの面から測ります。一番効く練習から始められます。")
                                       : L("前回から1か月たちました。同じ問題で、どこが伸びたかを比べます（約3分）。"))
                        .scaledFont(size: 13)
                        .foregroundStyle(Theme.muted)
                        .fixedSize(horizontal: false, vertical: true)
                    Button {
                        open = true
                    } label: {
                        Text(L("受ける"))
                            .scaledFont(size: 15, weight: .bold)
                            .foregroundStyle(.white)
                            .frame(maxWidth: .infinity, minHeight: 48)
                            .background(Theme.primary, in: Capsule())
                    }
                    .buttonStyle(PressableStyle())
                    .accessibilityIdentifier("checkup.open")
                }
                .coachCard()
            } else if let latest {
                Button {
                    open = true
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: "stethoscope")
                            .foregroundStyle(Theme.primaryInk)
                            .accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(L("発音の健康診断"))
                                .scaledFont(size: 14, weight: .bold)
                                .foregroundStyle(Theme.foreground)
                            Text(L("前回 \(latest.at.formatted(.dateTime.month().day()))・次は \(latest.at.addingTimeInterval(PronunciationCheckup.interval).formatted(.dateTime.month().day()))"))
                                .scaledFont(size: 12)
                                .foregroundStyle(Theme.muted)
                        }
                        Spacer(minLength: 0)
                        Image(systemName: "chevron.right")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(Theme.muted)
                            .accessibilityHidden(true)
                    }
                    .coachCard()
                }
                .buttonStyle(PressableStyle())
                .accessibilityIdentifier("checkup.row")
            }
        }
        .sheet(isPresented: $open, onDismiss: onDone) {
            CheckupView()
        }
    }
}
