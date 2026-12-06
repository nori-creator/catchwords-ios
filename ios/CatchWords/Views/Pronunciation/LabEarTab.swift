import SwiftUI

/// 発音ラボの「耳」タブ (`EarLab`): a learner reads the words; a native marks each syllable by ear without seeing the
/// engine; the table says how often the engine agrees with the ear.
struct LabEarTab: View {
    let store: LabStore
    @State private var ear = EarStore.shared
    @Environment(DexStore.self) private var dex
    @AppStorage("pron.ear.learner") private var learner = "L1"
    @AppStorage("pron.ear.rater") private var rater = "A"
    @State private var consented: Set<String> = LabConsent.all()
    @State private var ranges: [String: SpeakerRange] = NativeSpeakerRanges.all()
    @State private var remeasure = false
    @State private var recorder = VoiceRecorder()
    @State private var player = LabPlayer()
    @State private var current: NativePrompt?
    @State private var take: ProsodyTake?
    @State private var samples: [Float] = []
    @State private var message: String?
    @State private var report = EarReport()
    @State private var aiBands: [String: ProsodyBand] = [:]
    @State private var measuring = false
    @State private var confirmRemove = false

    private var code: String { learner.trimmingCharacters(in: .whitespaces) }
    private var codeValid: Bool { !code.isEmpty }
    /// Learners' consent and range live beside the natives' under their own key, so a code can never mix the two.
    private var key: String { "learner:\(code)" }
    private var consent: Bool { consented.contains(key) }
    private var range: SpeakerRange? { ranges[key] }
    private var raterCode: String { rater.trimmingCharacters(in: .whitespaces) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                introCard
                learnerCard
                if codeValid {
                    if range == nil || remeasure {
                        VoiceRangeCard(recorder: recorder, hasRange: range != nil) { measured in
                            NativeSpeakerRanges.save(measured, for: key)
                            ranges = NativeSpeakerRanges.all()
                            remeasure = false
                        } onCancel: {
                            remeasure = false
                        }
                    } else {
                        if let current { recordCard(current) }
                        wordList
                    }
                }
                raterCard
                agreementCard
            }
            .padding(16)
        }
        .onAppear(perform: refresh)
        .onChange(of: ear.ratings) { _, _ in refresh() }
        .onChange(of: ear.takes) { _, _ in refresh() }
        .onDisappear {
            recorder.cancel()
            player.stop()
        }
    }

    // MARK: Cards

    private var introCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(L("ネイティブの耳で採点"))
                .scaledFont(size: 17, weight: .heavy)
            Text(L("① 学習者が単語を読む → ② 台湾の人が聞いて、音節ごとに「正しい／違う」を押す → ③ アプリの判定が人の耳とどれだけ合うかを下の表で見ます。採点する人には、アプリの点数を見せません。"))
                .scaledFont(size: 13)
                .foregroundStyle(Theme.muted)
                .fixedSize(horizontal: false, vertical: true)
        }
        .coachCard()
    }

    private var learnerCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(L("学習者"))
                .scaledFont(size: 15, weight: .bold)
            TextField(L("記号（例：L1）"), text: $learner)
                .textInputAutocapitalization(.characters)
                .autocorrectionDisabled()
                .padding(10)
                .background(Theme.secondary, in: .rect(cornerRadius: 10))
            Text(L("学習者の録音は、ネイティブの手本には決して入りません。"))
                .scaledFont(size: 12)
                .foregroundStyle(Theme.muted)
                .fixedSize(horizontal: false, vertical: true)
            if codeValid {
                Toggle(isOn: Binding(get: { consent }, set: { on in
                    LabConsent.set(on, for: key)
                    consented = LabConsent.all()
                })) {
                    Text(L("この学習者は、精度の検査のために、声と分析した数値を保存することに同意しています"))
                        .scaledFont(size: 13, weight: .semibold)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            if let range, !remeasure {
                HStack {
                    Text(L("声の範囲：\(Int(range.lowHz.rounded())) Hz 〜 \(Int(range.highHz.rounded())) Hz"))
                        .scaledFont(size: 13, weight: .semibold, monospacedDigit: true)
                        .foregroundStyle(Theme.primaryInk)
                    Spacer()
                    Button(L("はかり直す")) { remeasure = true }
                        .scaledFont(size: 13, weight: .semibold)
                }
            }
            let mine = ear.takes.filter { $0.learner == code }
            if !mine.isEmpty {
                HStack {
                    Text(L("この学習者の録音：\(mine.count)回"))
                        .scaledFont(size: 13, monospacedDigit: true)
                    Spacer()
                    Button(L("全部消す"), role: .destructive) { confirmRemove = true }
                        .scaledFont(size: 13, weight: .semibold)
                }
                .confirmationDialog(L("この学習者の録音と採点を全部消しますか？"), isPresented: $confirmRemove,
                                    titleVisibility: .visible) {
                    Button(L("消す"), role: .destructive) { ear.removeLearner(code) }
                }
            }
        }
        .coachCard()
    }

    private func recordCard(_ prompt: NativePrompt) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                ZhuyinWordView(headword: prompt.tones.headword, zhuyin: prompt.zhuyin, size: 34, weight: .heavy,
                               color: Theme.foreground,
                               pinyin: prompt.zhuyin.flatMap { PinyinZhuyin.pinyin(fromZhuyin: $0, want: prompt.tones.syllables.count) },
                               language: "zh-TW")
                Spacer()
            }
            Text(L("手本を聞かずに、ふだんの自分の発音で読んでください。"))
                .scaledFont(size: 12)
                .foregroundStyle(Theme.muted)
                .fixedSize(horizontal: false, vertical: true)
            if let message {
                Text(message)
                    .scaledFont(size: 13, weight: .semibold)
                    .foregroundStyle(Theme.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: 10) {
                Button { record(prompt) } label: {
                    Label(recorder.phase == .recording ? L("止める") : (take == nil ? L("録音する") : L("録り直す")),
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
                Button { save(prompt) } label: {
                    Text(L("保存"))
                        .scaledFont(size: 15, weight: .bold)
                        .foregroundStyle(Theme.primaryInk)
                        .frame(maxWidth: .infinity, minHeight: 48)
                        .background(Theme.primary.opacity(0.12), in: Capsule())
                }
                .buttonStyle(PressableStyle())
                .disabled(take == nil || !consent)
            }
            if !consent {
                Text(L("保存するには、上の同意をオンにしてください"))
                    .scaledFont(size: 12)
                    .foregroundStyle(Theme.destructive)
            }
        }
        .coachCard()
    }

    private var wordList: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(L("読む単語"))
                .scaledFont(size: 15, weight: .bold)
            Text(L("1つの単語を1〜2回。何日かに分けて読むと、いろいろな間違いが集まります。"))
                .scaledFont(size: 12)
                .foregroundStyle(Theme.muted)
                .fixedSize(horizontal: false, vertical: true)
            ForEach(prompts) { p in
                let count = ear.takes.filter { $0.learner == code && $0.headword == p.tones.headword }.count
                Button {
                    current = p
                    clearTake()
                } label: {
                    HStack {
                        Text(verbatim: p.tones.headword)
                            .scaledFont(size: 16, weight: .semibold)
                            .foregroundStyle(Theme.foreground)
                        Text(verbatim: p.zhuyin ?? "")
                            .scaledFont(size: 12)
                            .foregroundStyle(Theme.muted)
                        Spacer()
                        if count > 0 {
                            Text(verbatim: "\(count)")
                                .scaledFont(size: 13, weight: .bold, monospacedDigit: true)
                                .foregroundStyle(Theme.primaryInk)
                        }
                        Image(systemName: current?.id == p.id ? "largecircle.fill.circle" : "circle")
                            .foregroundStyle(current?.id == p.id ? Theme.primary : Theme.muted)
                    }
                    .padding(.vertical, 6)
                }
                .buttonStyle(.plain)
                Divider().overlay(Theme.border)
            }
        }
        .coachCard()
    }

    private var raterCard: some View {
        let left = raterCode.isEmpty ? 0 : ear.unrated(by: raterCode).count
        return VStack(alignment: .leading, spacing: 12) {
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
                EarRatingView(rater: raterCode)
            } label: {
                Text(left > 0 ? L("採点を始める（あと\(left)件）") : L("採点するものはありません"))
                    .scaledFont(size: 15, weight: .bold)
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity, minHeight: 48)
                    .background(left > 0 ? Theme.primary : Theme.muted, in: Capsule())
            }
            .disabled(left == 0)
        }
        .coachCard()
    }

    private var agreementCard: some View {
        let r = report
        let missing = headwordsWithoutBand
        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(L("アプリの判定と人の耳"))
                    .scaledFont(size: 15, weight: .bold)
                Spacer()
                switch passes(r) {
                case .some(true):
                    Text(L("合格")).scaledFont(size: 13, weight: .heavy).foregroundStyle(Theme.ok)
                case .some(false):
                    Text(L("未達")).scaledFont(size: 13, weight: .heavy).foregroundStyle(Theme.destructive)
                case .none:
                    Text(L("データ不足")).scaledFont(size: 13, weight: .semibold).foregroundStyle(Theme.muted)
                }
            }
            Text(L("合格ライン：耳が「正しい」とした音節の95%以上を範囲内、「違う」とした音節の90%以上を見つける（それぞれ20音節以上で判定）"))
                .scaledFont(size: 12)
                .foregroundStyle(Theme.muted)
                .fixedSize(horizontal: false, vertical: true)
            metric(L("耳が「正しい」→ 範囲内"), r.earRightPassed, r.earRight, pass: LabEvaluation.correctPass)
            metric(L("耳が「違う」→ 見つけた"), r.earWrongCaught, r.earWrong, pass: LabEvaluation.detectPass)
            metric(L("耳が「違う」→ 65点未満（違う）"), r.earWrongStrong, r.earWrong, pass: nil)
            metric(L("違う音節が1つの録音 → 場所も当てた"), r.oneWrongLocated, r.oneWrong, pass: nil)
            if r.pairs > 0 {
                metric(L("2人の耳の一致"), r.pairsAgreed, r.pairs, pass: nil)
                if let k = r.kappa {
                    Text(L("一致の度合い（κ）：\(String(format: "%.2f", k))　0.6 以上なら、人の耳どうしがよく合っています"))
                        .scaledFont(size: 12, monospacedDigit: true)
                        .foregroundStyle(Theme.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            if !r.heard.isEmpty {
                Text(L("耳が聞いた声調（ほしい声調 → 聞こえた声調）"))
                    .scaledFont(size: 13, weight: .semibold)
                    .padding(.top, 4)
                ForEach(r.heard.sorted { $0.value > $1.value }.prefix(6), id: \.key) { pair in
                    Text(verbatim: "\(pair.key)　\(pair.value)")
                        .scaledFont(size: 12, monospacedDigit: true)
                        .foregroundStyle(Theme.muted)
                }
            }
            if r.disputed > 0 {
                Text(L("耳の意見が分かれた・分からなかった音節：\(r.disputed)（表に入れません）"))
                    .scaledFont(size: 12)
                    .foregroundStyle(Theme.muted)
            }
            if r.unjudged > 0 {
                Text(L("比べる手本が無かった録音：\(r.unjudged)回"))
                    .scaledFont(size: 12)
                    .foregroundStyle(Theme.muted)
                if !missing.isEmpty {
                    Button(action: measureAI) {
                        HStack {
                            if measuring { ProgressView() }
                            Text(L("AI 音声の手本も測る（\(missing.count)語）"))
                                .scaledFont(size: 14, weight: .semibold)
                        }
                    }
                    .disabled(measuring)
                }
            }
        }
        .coachCard()
    }

    private func metric(_ title: String, _ hit: Int, _ all: Int, pass: Double?) -> some View {
        let rate = all > 0 ? Double(hit) / Double(all) : nil
        return HStack {
            Text(title)
                .scaledFont(size: 13)
                .foregroundStyle(Theme.foreground)
                .fixedSize(horizontal: false, vertical: true)
            Spacer()
            Text(verbatim: "\(hit)/\(all)")
                .scaledFont(size: 13, monospacedDigit: true)
                .foregroundStyle(Theme.muted)
            Text(verbatim: rate.map { "\(Int(($0 * 100).rounded()))%" } ?? "—")
                .scaledFont(size: 14, weight: .bold, monospacedDigit: true)
                .foregroundStyle(rate.flatMap { r in pass.map { r >= $0 ? Theme.ok : Theme.destructive } } ?? Theme.foreground)
                .frame(minWidth: 48, alignment: .trailing)
        }
    }

    private func passes(_ r: EarReport) -> Bool? {
        guard r.earRight >= LabEvaluation.minimumEach, r.earWrong >= LabEvaluation.minimumEach,
              let a = r.rightRate, let b = r.caughtRate else { return nil }
        return a >= LabEvaluation.correctPass && b >= LabEvaluation.detectPass
    }

    // MARK: Words and actions

    private var prompts: [NativePrompt] {
        var seen = Set<String>()
        var out: [NativePrompt] = []
        for p in NativePrompt.bundled where seen.insert(p.tones.headword).inserted { out.append(p) }
        for s in dex.stickers {
            guard let w = s.word, !seen.contains(w.headword),
                  let tones = WordTones.make(headword: w.headword, zhuyin: w.readingZhuyin, pinyin: w.pinyin) else { continue }
            seen.insert(w.headword)
            out.append(NativePrompt(tones: tones, zhuyin: w.readingZhuyin, pinyin: w.pinyin))
        }
        return out
    }

    /// Rated words no native has read (nor a word with the same tones): only the AI voice can give them a band.
    private var headwordsWithoutBand: [String] {
        let rated = Set(ear.ratings.map(\.takeID))
        let words = Set(ear.takes.filter { rated.contains($0.id) }.map(\.headword))
        let natives = Set(store.correctTakes().map(\.headword))
        return words.filter { !natives.contains($0) && aiBands[$0] == nil }.sorted()
    }

    private func refresh() {
        report = EarAgreement.evaluate(takes: ear.takes, ratings: ear.ratings, natives: store.takes, aiBands: aiBands)
    }

    private func measureAI() {
        guard !measuring else { return }
        measuring = true
        Task {
            defer {
                measuring = false
                refresh()
            }
            for h in headwordsWithoutBand {
                guard let t = ear.takes.first(where: { $0.headword == h }),
                      let tones = WordTones.make(headword: h, zhuyin: t.zhuyin, pinyin: nil),
                      let ref = await NativeReferenceLoader.fromAIVoice(tones) else { continue }
                aiBands[h] = ref.band
            }
        }
    }

    private func clearTake() {
        take = nil
        samples = []
        message = nil
    }

    private func record(_ prompt: NativePrompt) {
        if recorder.phase == .recording {
            recorder.stop()
            return
        }
        player.stop()
        message = nil
        Task {
            guard await VoiceRecorder.requestPermission() else {
                message = L("マイクの使用が許可されていません。設定でマイクをオンにすると、発音をチェックできます。")
                return
            }
            let n = prompt.tones.syllables.count
            do {
                try recorder.start { recorded in
                    Task {
                        let measured = await Task.detached(priority: .userInitiated) {
                            ProsodyAnalyzer.analyzeWithTrace(recorded, syllables: n)
                        }.value
                        samples = recorded
                        take = measured?.take
                        message = measured == nil
                            ? L("うまく聞き取れませんでした。静かな所で、少し大きな声ではっきり言ってみてください。") : nil
                    }
                }
            } catch {
                message = L("録音を始められませんでした")
            }
        }
    }

    private func save(_ prompt: NativePrompt) {
        guard let take, let range, consent, !samples.isEmpty else { return }
        ear.add(LearnerTake(id: UUID(), at: Date(), learner: code, headword: prompt.tones.headword, zhuyin: prompt.zhuyin,
                            tones: prompt.tones.syllables.map(\.tone), range: range, take: take),
                samples: samples)
        Haptics.success()
        message = L("保存しました")
        self.take = nil
        samples = []
    }
}

/// A native marks a learner's recordings one by one: listen, then for each syllable 「正しい」「違う」「分からない」 (and,
/// when wrong, which tone they heard). The app's score is never shown here, so the ear is not led by it.
struct EarRatingView: View {
    let rater: String
    @State private var ear = EarStore.shared
    @State private var player = LabPlayer()
    @State private var queue: [LearnerTake] = []
    @State private var skipped: Set<UUID> = []
    @State private var marks: [EarMark?] = []
    @State private var done = 0

    private var current: LearnerTake? { queue.first }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if let take = current {
                    Text(L("あと\(queue.count)件・今回\(done)件"))
                        .scaledFont(size: 13, weight: .semibold, monospacedDigit: true)
                        .foregroundStyle(Theme.muted)
                    wordCard(take)
                    ForEach(take.tones.indices, id: \.self) { i in syllableRow(take, i) }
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
            queue = ear.unrated(by: rater)
            begin()
        }
        .onDisappear { player.stop() }
    }

    private var complete: Bool { !marks.isEmpty && marks.allSatisfy { $0 != nil } }

    private func wordCard(_ take: LearnerTake) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            ZhuyinWordView(headword: take.headword, zhuyin: take.zhuyin, size: 40, weight: .heavy, color: Theme.foreground,
                           pinyin: take.zhuyin.flatMap { PinyinZhuyin.pinyin(fromZhuyin: $0, want: take.tones.count) },
                           language: "zh-TW")
            Text(L("台湾でふつうに聞いて、自然に聞こえるかで判断してください。"))
                .scaledFont(size: 12)
                .foregroundStyle(Theme.muted)
                .fixedSize(horizontal: false, vertical: true)
            Button { play(take) } label: {
                Label(L("もう一度聞く"), systemImage: "speaker.wave.2.fill")
                    .scaledFont(size: 15, weight: .bold)
                    .foregroundStyle(Theme.primaryInk)
                    .frame(maxWidth: .infinity, minHeight: 46)
                    .background(Theme.primary.opacity(0.12), in: Capsule())
            }
            .buttonStyle(PressableStyle())
        }
        .coachCard()
    }

    private func syllableRow(_ take: LearnerTake, _ i: Int) -> some View {
        let chars = take.headword.filter { !$0.isWhitespace }.map(String.init)
        let mark = marks.indices.contains(i) ? marks[i] : nil
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                Text(verbatim: chars.indices.contains(i) ? chars[i] : "?")
                    .scaledFont(size: 28, weight: .heavy)
                    .frame(minWidth: 36)
                choice(L("正しい"), "checkmark", Theme.ok, selected: mark?.verdict == .right) { set(i, .right) }
                choice(L("違う"), "xmark", Theme.destructive, selected: mark?.verdict == .wrong) { set(i, .wrong()) }
                choice(L("分からない"), "questionmark", Theme.muted, selected: mark?.verdict == .unsure) { set(i, .unsure) }
            }
            if mark?.verdict == .wrong {
                HStack(spacing: 8) {
                    Text(L("聞こえた声調"))
                        .scaledFont(size: 12)
                        .foregroundStyle(Theme.muted)
                    ForEach([1, 2, 3, 4, 5], id: \.self) { t in
                        let on = mark?.heard == t
                        Button { set(i, .wrong(on ? nil : t)) } label: {
                            Text(verbatim: t == 5 ? "˙" : "\(t)")
                                .scaledFont(size: 15, weight: .bold, monospacedDigit: true)
                                .foregroundStyle(on ? .white : Theme.foreground)
                                .frame(width: 36, height: 32)
                                .background(on ? Theme.destructive : Theme.secondary, in: .rect(cornerRadius: 8))
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(Self.toneName(t))
                    }
                }
            }
        }
        .coachCard()
    }

    private func choice(_ title: String, _ icon: String, _ color: Color, selected: Bool,
                        action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 2) {
                Image(systemName: icon).font(.system(size: 15, weight: .bold))
                Text(title).scaledFont(size: 11, weight: .semibold)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
            .foregroundStyle(selected ? .white : color)
            .frame(maxWidth: .infinity, minHeight: 48)
            .background(selected ? color : color.opacity(0.1), in: .rect(cornerRadius: 12))
        }
        .buttonStyle(.plain)
    }

    static func toneName(_ t: Int) -> String {
        switch t {
        case 1: L("第1声")
        case 2: L("第2声")
        case 3: L("第3声")
        case 4: L("第4声")
        default: L("軽声")
        }
    }

    private func set(_ i: Int, _ mark: EarMark) {
        guard marks.indices.contains(i) else { return }
        marks[i] = mark
        Haptics.selection()
    }

    private func begin() {
        guard let take = current else { return }
        marks = Array(repeating: nil, count: take.tones.count)
        play(take)
    }

    private func play(_ take: LearnerTake) { player.play(url: EarStore.audioURL(take.id)) }

    private func skip(_ take: LearnerTake) {
        skipped.insert(take.id)
        queue = ear.unrated(by: rater, skipped: skipped)
        if queue.first?.id == take.id, queue.count == 1 { return }
        begin()
    }

    private func submit(_ take: LearnerTake) {
        let filled = marks.compactMap { $0 }
        guard filled.count == take.tones.count else { return }
        ear.rate(take.id, rater: rater, marks: filled)
        done += 1
        Haptics.success()
        queue = ear.unrated(by: rater, skipped: skipped)
        begin()
    }
}
