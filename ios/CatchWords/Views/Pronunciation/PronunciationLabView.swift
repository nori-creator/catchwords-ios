import AVFoundation
import SwiftUI

/// 開発者の「発音ラボ」(段0「精度の土台」, owner 2026-11-29: 「ELSA Speak 以上…最高品質の AI の技術を科学的に詰め込んだ」).
/// Taiwanese speakers (partner, friends) read words on the developer's phone — the right way, and on purpose with one
/// tone changed. Every recording keeps its numbers and its audio on this phone (`LabStore`); the accuracy table measures
/// the engine against them (`LabEvaluation`), the phone's own recognition is tried on each (`WordRecognizer`), and
/// everything can be exported as one file. The right readings also become the natives' band of the learner's screen on
/// this phone (`NativeReferenceLoader`).
struct PronunciationLabView: View {
    enum Tab: String, CaseIterable, Identifiable {
        case record, sentence, ear, accuracy, recognition, export
        var id: String { rawValue }
    }

    @Environment(\.dismiss) private var dismiss
    @State private var tab: Tab = .record
    @State private var store = LabStore.shared

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                Picker("", selection: $tab) {
                    Text(L("録音")).tag(Tab.record)
                    Text(L("文")).tag(Tab.sentence)
                    Text(L("耳")).tag(Tab.ear)
                    Text(L("精度")).tag(Tab.accuracy)
                    Text(L("認識")).tag(Tab.recognition)
                    Text(L("書き出し")).tag(Tab.export)
                }
                .pickerStyle(.segmented)
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
                switch tab {
                case .record: LabRecordTab(store: store)
                case .sentence: LabSentenceTab()
                case .ear: LabEarTab(store: store)
                case .accuracy: LabAccuracyTab(store: store)
                case .recognition: LabRecognitionTab(store: store)
                case .export: LabExportTab(store: store)
                }
            }
            .background(Theme.background.ignoresSafeArea())
            .navigationTitle(L("発音ラボ"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button(L("閉じる")) { dismiss() }
                }
            }
            .navigationDestination(for: UUID.self) { id in
                if let take = store.takes.first(where: { $0.id == id }) {
                    LabTakeDetailView(take: take, store: store)
                }
            }
        }
    }
}

// MARK: - Record

private struct LabRecordTab: View {
    /// Read the word as it is, with a tone changed, or with one consonant or vowel changed (the tones kept).
    private enum ReadMode: Hashable { case right, tone, sound }

    let store: LabStore
    @Environment(DexStore.self) private var dex
    @AppStorage("pron.native.speaker") private var speaker = "A"
    @AppStorage("pron.native.gender") private var gender = "female"
    @State private var consented: Set<String> = LabConsent.all()
    @State private var recorder = VoiceRecorder()
    @State private var ranges: [String: SpeakerRange] = NativeSpeakerRanges.all()
    @State private var remeasure = false
    @State private var current: NativePrompt?
    @State private var mode: ReadMode = .right
    @State private var variant: [Int]?
    /// In 「音を変えて読む」: the consonant or vowel to say as another this time.
    @State private var soundChange: SoundChange?
    @State private var take: ProsodyTake?
    /// The take's pitch every 10 ms from its first voice (semitones), for the chart.
    @State private var takePitch: [Double?] = []
    @State private var samples: [Float] = []
    @State private var reference: NativeReference?
    @State private var message: String?
    @State private var player = LabPlayer()

    private var code: String { speaker.trimmingCharacters(in: .whitespaces) }
    private var codeValid: Bool { code.range(of: "^[A-Za-z0-9_-]{1,16}$", options: .regularExpression) != nil }
    private var range: SpeakerRange? { ranges[code] }
    private var consent: Bool { consented.contains(code) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                speakerCard
                if codeValid {
                    if range == nil || remeasure {
                        VoiceRangeCard(recorder: recorder, hasRange: range != nil) { measured in
                            NativeSpeakerRanges.save(measured, for: code)
                            ranges = NativeSpeakerRanges.all()
                            remeasure = false
                        } onCancel: {
                            remeasure = false
                        }
                    } else {
                        if let current { recordCard(current) }
                        if let current { takesCard(current) }
                        wordList
                    }
                }
            }
            .padding(16)
        }
        .onDisappear {
            recorder.cancel()
            player.stop()
        }
        .onChange(of: speaker) { _, _ in
            if let current { Task { await loadReference(current) } }
        }
    }

    // MARK: Speaker

    private var speakerCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(L("話す人"))
                .scaledFont(size: 15, weight: .bold)
            HStack(spacing: 10) {
                TextField(L("記号（例：A）"), text: $speaker)
                    .textInputAutocapitalization(.characters)
                    .autocorrectionDisabled()
                    .padding(10)
                    .background(Theme.secondary, in: .rect(cornerRadius: 10))
                Picker(L("性別"), selection: $gender) {
                    Text(L("女性")).tag("female")
                    Text(L("男性")).tag("male")
                    Text(L("その他")).tag("other")
                }
                .pickerStyle(.menu)
            }
            Text(L("名前は保存しません。記号と、話す人の対応はあなただけが持ってください。"))
                .scaledFont(size: 12)
                .foregroundStyle(Theme.muted)
                .fixedSize(horizontal: false, vertical: true)
            if codeValid {
                Toggle(isOn: Binding(get: { consent }, set: { on in
                    LabConsent.set(on, for: code)
                    consented = LabConsent.all()
                })) {
                    Text(L("この人は、発音の手本と精度の検査のために、声と分析した数値を保存することに同意しています"))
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
        }
        .coachCard()
    }

    // MARK: One word

    /// The tones to say now: the word's own, or the changed reading.
    private func said(_ prompt: NativePrompt) -> [Int] {
        let right = prompt.tones.syllables.map(\.tone)
        return mode == .tone ? (variant ?? right) : right
    }

    private func recordCard(_ prompt: NativePrompt) -> some View {
        let right = prompt.tones.syllables.map(\.tone)
        let tones = said(prompt)
        let changed = tones.indices.filter { tones[$0] != right[$0] }
        let count = prompt.tones.syllables.count
        let sound = mode == .sound ? soundChange : nil
        let soundZhuyin = sound.flatMap { SoundChangePlan.zhuyin(prompt.zhuyin, count: count, change: $0) }
        let shown = soundZhuyin ?? WrongTonePlan.zhuyin(prompt.zhuyin, tones: tones) ?? prompt.zhuyin
        let isChanged = !changed.isEmpty || soundZhuyin != nil
        let normalized = take.flatMap { t in range.map { NormalizedSyllable.make(t, range: $0) } }
        let score = normalized.flatMap { n in reference.flatMap { ProsodyScore.score(n, against: $0.band) } }
        return VStack(alignment: .leading, spacing: 12) {
            Picker("", selection: $mode) {
                Text(L("正しく読む")).tag(ReadMode.right)
                Text(L("声調を変える")).tag(ReadMode.tone)
                Text(L("音を変える")).tag(ReadMode.sound)
            }
            .pickerStyle(.segmented)
            .onChange(of: mode) { _, now in
                switch now {
                case .right: break
                case .tone: pickVariant(prompt)
                case .sound: pickSound(prompt)
                }
                clearTake()
            }
            HStack(alignment: .center) {
                ZhuyinWordView(headword: prompt.tones.headword, zhuyin: shown, size: 34, weight: .heavy,
                               color: isChanged ? Theme.destructive : Theme.foreground,
                               pinyin: shown.flatMap { PinyinZhuyin.pinyin(fromZhuyin: $0, want: tones.count) },
                               language: "zh-TW")
                Spacer()
                if !isChanged { DetailSpeakButton(text: prompt.tones.headword) }
            }
            if let sound, soundZhuyin != nil {
                HStack {
                    Text(verbatim: SoundChangePlan.line(prompt.tones.headword, zhuyin: prompt.zhuyin, count: count, change: sound) ?? "")
                        .scaledFont(size: 14, weight: .bold)
                        .foregroundStyle(Theme.destructive)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer()
                    Button(L("別の変え方")) {
                        pickSound(prompt, skipping: soundChange)
                        clearTake()
                    }
                    .scaledFont(size: 13, weight: .semibold)
                }
                Text(L("声調はそのまま、この音だけを変えて読んでください"))
                    .scaledFont(size: 12)
                    .foregroundStyle(Theme.muted)
            } else if mode == .sound {
                Text(L("この単語は、音を変える読み方がありません"))
                    .scaledFont(size: 13)
                    .foregroundStyle(Theme.muted)
            } else if !changed.isEmpty {
                HStack {
                    Text(changed.map { i in
                        L("「\(prompt.tones.syllables[i].char)」を\(Self.toneName(tones[i]))で")
                    }.joined(separator: " "))
                        .scaledFont(size: 14, weight: .bold)
                        .foregroundStyle(Theme.destructive)
                    Spacer()
                    Button(L("別の変え方")) {
                        pickVariant(prompt, skipping: variant)
                        clearTake()
                    }
                    .scaledFont(size: 13, weight: .semibold)
                }
            } else if mode == .tone {
                Text(L("この単語は、声調を変える読み方がありません"))
                    .scaledFont(size: 13)
                    .foregroundStyle(Theme.muted)
            }
            if recorder.phase == .recording {
                ProsodyChartView(syllables: prompt.tones.syllables, band: reference?.band,
                                 trace: ProsodyChartView.trace(recorder.live, range: range), recording: true, height: 230)
            } else if let normalized {
                ProsodyChartView(syllables: prompt.tones.syllables, band: reference?.band, take: normalized,
                                 totals: score?.syllables.map(\.total),
                                 trace: ProsodyChartView.trace(takePitch, range: range, from: 0), height: 230)
            }
            if let score {
                HStack(spacing: 8) {
                    Text(verbatim: "\(score.total)")
                        .scaledFont(size: 26, weight: .heavy, monospacedDigit: true)
                        .foregroundStyle(ProsodyChartView.color(score.total))
                    Text(Self.referenceLine(reference?.source))
                        .scaledFont(size: 12)
                        .foregroundStyle(Theme.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
            } else if take != nil, reference == nil {
                Text(L("比べる手本がまだありません（ほかの人の録音か AI 音声が要ります）"))
                    .scaledFont(size: 12)
                    .foregroundStyle(Theme.muted)
            }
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
                .disabled((mode == .tone && changed.isEmpty) || (mode == .sound && soundZhuyin == nil))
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

    /// This speaker's recordings of the word, newest first.
    private func takesCard(_ prompt: NativePrompt) -> some View {
        let mine = store.takes.filter { $0.speaker == code && $0.headword == prompt.tones.headword }.reversed()
        return Group {
            if !mine.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text(L("この人の録音"))
                        .scaledFont(size: 15, weight: .bold)
                    ForEach(Array(mine)) { t in
                        NavigationLink(value: t.id) { LabTakeRow(take: t) }
                        Divider().overlay(Theme.border)
                    }
                }
                .coachCard()
            }
        }
    }

    // MARK: Words

    private var wordList: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(L("読む単語（声調の組み合わせ順）"))
                .scaledFont(size: 15, weight: .bold)
            Text(L("1つの単語を、正しく2回・声調を変えて2回読んでもらうと、精度の表が作れます。何人かに読んでもらうほど正確になります。"))
                .scaledFont(size: 12)
                .foregroundStyle(Theme.muted)
                .fixedSize(horizontal: false, vertical: true)
            Text(L("「音を変える」は、子音か母音を1つだけわざと変えて読みます（声調はそのまま）。学習者のよくある間違いを、子音・母音の判定が見つけられるかを台湾の声で測ります。"))
                .scaledFont(size: 12)
                .foregroundStyle(Theme.muted)
                .fixedSize(horizontal: false, vertical: true)
            Text(L("1字だけの語は、学習者に教える時のように、ゆっくりていねいに読んでもらってください。ていねいに言った声調の形を、いろいろな人の声で学ばせます。"))
                .scaledFont(size: 12)
                .foregroundStyle(Theme.muted)
                .fixedSize(horizontal: false, vertical: true)
            ForEach(prompts) { p in
                let mine = store.takes.filter { $0.speaker == code && $0.headword == p.tones.headword }
                Button {
                    current = p
                    mode = .right
                    variant = nil
                    soundChange = nil
                    clearTake()
                    Task { await loadReference(p) }
                } label: {
                    HStack {
                        Text(verbatim: p.tones.headword)
                            .scaledFont(size: 18, weight: .bold)
                            .foregroundStyle(current?.id == p.id ? Theme.primaryInk : Theme.foreground)
                        Text(verbatim: p.tones.syllables.map(\.pinyin).joined(separator: " "))
                            .scaledFont(size: 13)
                            .foregroundStyle(Theme.muted)
                        Spacer()
                        Text(verbatim: p.tones.pattern ?? "")
                            .scaledFont(size: 12, weight: .semibold, monospacedDigit: true)
                            .foregroundStyle(Theme.muted)
                        Text(verbatim: "✓\(mine.filter(\.isCorrect).count) ✗\(mine.filter { !$0.isCorrect && !$0.isSoundChange }.count)"
                             + (mine.contains(where: \.isSoundChange) ? " ⇄\(mine.filter(\.isSoundChange).count)" : ""))
                            .scaledFont(size: 13, weight: .bold, monospacedDigit: true)
                            .foregroundStyle(mine.isEmpty ? Theme.muted : Theme.ok)
                            .frame(minWidth: 56, alignment: .trailing)
                    }
                    .padding(.vertical, 6)
                }
                Divider().overlay(Theme.border)
            }
        }
        .coachCard()
    }

    /// The bundled tone combinations first, then the developer's own words.
    private var prompts: [NativePrompt] {
        var seen = Set<String>()
        var out: [NativePrompt] = []
        for p in NativePrompt.bundled where seen.insert(p.tones.headword).inserted { out.append(p) }
        // One syllable in each of the four tones (the listening drill's sets): the judge heard a 3rd tone said alone
        // and carefully as a 2nd (lab README, 2026-12-07), and two public voices were too few to learn its shape.
        for c in ListeningDrill.sets.flatMap(\.choices) where !seen.contains(c.text) {
            guard let tones = WordTones.make(headword: c.text, zhuyin: c.zhuyin, pinyin: c.pinyin) else { continue }
            seen.insert(c.text)
            out.append(NativePrompt(tones: tones, zhuyin: c.zhuyin, pinyin: c.pinyin))
        }
        for p in NativePrompt.sentences where seen.insert(p.tones.headword).inserted { out.append(p) }
        for s in dex.stickers {
            guard let w = s.word, !seen.contains(w.headword),
                  let tones = WordTones.make(headword: w.headword, zhuyin: w.readingZhuyin, pinyin: w.pinyin) else { continue }
            seen.insert(w.headword)
            out.append(NativePrompt(tones: tones, zhuyin: w.readingZhuyin, pinyin: w.pinyin))
        }
        return out
    }

    // MARK: Actions

    private func clearTake() {
        take = nil
        takePitch = []
        samples = []
        message = nil
    }

    private func pickVariant(_ prompt: NativePrompt, skipping: [Int]? = nil) {
        let right = prompt.tones.syllables.map(\.tone)
        var recorded = store.takes
            .filter { $0.speaker == code && $0.headword == prompt.tones.headword && !$0.isCorrect && !$0.isSoundChange }
            .map(\.saidTones)
        if let skipping { recorded.append(skipping) }
        variant = WrongTonePlan.next(for: right, recorded: recorded)
    }

    private func pickSound(_ prompt: NativePrompt, skipping: SoundChange? = nil) {
        let recorded = store.takes
            .filter { $0.speaker == code && $0.headword == prompt.tones.headword }
            .compactMap(\.sound)
        soundChange = SoundChangePlan.next(zhuyin: prompt.zhuyin, count: prompt.tones.syllables.count,
                                           recorded: recorded, skipping: skipping)
    }

    /// Compared with while recording: the other natives' right readings (never this speaker's own), else the AI voice.
    private func loadReference(_ prompt: NativePrompt) async {
        reference = nil
        let others = store.correctTakes(excludingSpeaker: code)
        let rec = { (t: LabTake) in NativeProsodyRecording(speaker: t.speaker, range: t.range, take: t.take, headword: t.headword) }
        let own = others.filter { $0.headword == prompt.tones.headword }.map(rec)
        let pattern = others.filter { $0.headword != prompt.tones.headword && $0.pattern != nil
            && $0.pattern == prompt.tones.pattern }.map(rec)
        if let natives = NativeBandRule.build(headword: prompt.tones.headword, syllables: prompt.tones.syllables.count,
                                              own: own, pattern: pattern) {
            reference = natives
        } else {
            reference = await NativeReferenceLoader.fromAIVoice(prompt.tones)
        }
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
                        takePitch = measured?.pitch ?? []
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
        let entry = LabTake(id: UUID(), at: Date(), speaker: code, gender: gender, headword: prompt.tones.headword,
                            zhuyin: prompt.zhuyin, correctTones: prompt.tones.syllables.map(\.tone),
                            saidTones: said(prompt), range: range, take: take, heard: nil, heardBy: nil,
                            sound: mode == .sound ? soundChange : nil)
        store.add(entry, samples: samples)
        NativeReferenceLoader.forgetAll()
        Haptics.success()
        message = L("保存しました")
        self.take = nil
        takePitch = []
        samples = []
        switch mode {
        case .right: break
        case .tone: pickVariant(prompt)
        case .sound: pickSound(prompt)
        }
        Task { await LabRecognition.run(entry.id, store: store) }
    }

    static func toneName(_ tone: Int) -> String {
        switch tone {
        case 1: L("第1声")
        case 2: L("第2声")
        case 3: L("第3声")
        case 4: L("第4声")
        default: L("軽声")
        }
    }

    static func referenceLine(_ source: ReferenceSource?) -> String {
        switch source {
        case .natives(let speakers, let recordings, let sameWord):
            sameWord ? L("ほかのネイティブ \(speakers)人・\(recordings)回の録音と比べて")
                : L("同じ声調のほかの単語（\(speakers)人・\(recordings)回）と比べて")
        case .aiVoice: L("AI 音声と比べて（ほかのネイティブの録音がまだありません）")
        case nil: ""
        }
    }
}

/// One recording in a list: who, what they said, what the phone heard.
private struct LabTakeRow: View {
    let take: LabTake

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: take.isCorrect ? "checkmark.circle.fill"
                  : take.isSoundChange ? "waveform.badge.exclamationmark" : "arrow.triangle.swap")
                .foregroundStyle(take.isCorrect ? Theme.ok : Theme.destructive)
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: "\(take.headword)  \(take.saidZhuyin ?? "")")
                    .scaledFont(size: 15, weight: .semibold)
                    .foregroundStyle(Theme.foreground)
                Text(verbatim: "\(take.speaker) · \(take.saidTones.map(String.init).joined(separator: "-"))"
                    + (take.sound.map { " · \($0.from) → \($0.to)" } ?? "")
                    + (take.heard.map { " · 🎙 \($0.isEmpty ? "—" : $0)" } ?? ""))
                    .scaledFont(size: 12)
                    .foregroundStyle(Theme.muted)
            }
            Spacer()
            Image(systemName: "chevron.right")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Theme.muted)
        }
        .padding(.vertical, 4)
    }
}

// MARK: - Accuracy

private struct LabAccuracyTab: View {
    let store: LabStore
    @State private var results: [LabResult] = []
    @State private var summaries: [LabReference: LabSummary] = [:]
    @State private var aiBands: [String: ProsodyBand] = [:]
    @State private var measuring = false
    @State private var progress = 0
    @State private var reference: LabReference = .otherSpeakers
    @State private var breath: BreathLab.Report?
    @State private var gate: GateLab.Report?

    private var headwords: [String] { Array(Set(store.takes.map(\.headword))).sorted() }
    /// Changes when a recording is added or run through recognition.
    private var gateKey: String { "\(store.takes.count)-\(store.takes.filter { !$0.needsRecognition }.count)" }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                VStack(alignment: .leading, spacing: 8) {
                    Text(L("合格ライン：正しい読みの95%以上を「範囲内」、変えた声調の90%以上を見つける（それぞれ20回以上で判定）"))
                        .scaledFont(size: 12)
                        .foregroundStyle(Theme.muted)
                        .fixedSize(horizontal: false, vertical: true)
                    Button(action: measureAI) {
                        HStack {
                            if measuring { ProgressView() }
                            Text(measuring ? L("AI 音声を測っています（\(progress)/\(headwords.count)）")
                                 : L("AI 音声の手本も測る（\(headwords.count)語）"))
                                .scaledFont(size: 14, weight: .semibold)
                        }
                    }
                    .disabled(measuring || headwords.isEmpty)
                }
                .coachCard()
                gateCard
                gateMissesCard
                ForEach(LabReference.allCases) { ref in summaryCard(ref) }
                missesCard
                breathCard
            }
            .padding(16)
        }
        .task(id: store.takes.count + aiBands.count) { await evaluate() }
        .task(id: store.takes.count) { await evaluateBreath() }
        .task(id: gateKey) { await evaluateGate() }
    }

    private func evaluateGate() async {
        let takes = store.takes
        gate = await Task.detached(priority: .userInitiated) {
            GateLab.evaluate(takes, ears: GateLab.earTones(takes))
        }.value
    }

    /// The review's pass line on these recordings — the decision a learner gets (`SpeakGate`), with this phone's
    /// recognition and without it.
    private var gateCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(L("復習の合格ライン（本番と同じ判定）"))
                .scaledFont(size: 15, weight: .bold)
            Text(L("復習で声に出して答えた時と同じ決まりで、ここの録音を判定します。言葉はこの iPhone の音声認識、声調は台湾の人 325 人の声から学んだ判定で見ます。"))
                .scaledFont(size: 12)
                .foregroundStyle(Theme.muted)
                .fixedSize(horizontal: false, vertical: true)
            if let g = gate {
                Text(L("この iPhone の音声認識あり"))
                    .scaledFont(size: 13, weight: .semibold)
                    .padding(.top, 4)
                metric(L("正しい読み → 合格"), g.withRecognition.right.hit, g.withRecognition.right.all,
                       pass: LabEvaluation.correctPass)
                metric(L("変えた声調 → もう一度"), g.withRecognition.tone.hit, g.withRecognition.tone.all,
                       pass: LabEvaluation.detectPass)
                metric(L("変えた音 → もう一度"), g.withRecognition.sound.hit, g.withRecognition.sound.all,
                       pass: LabEvaluation.detectPass)
                // How lenient this phone's recognition is with a tone said wrong, and what the tone judge would add.
                Text(L("音声認識が声調の違いを見逃すか"))
                    .scaledFont(size: 13, weight: .semibold)
                    .padding(.top, 4)
                metric(L("変えた声調なのに「その語」と聞いた"), g.leniency.toneTakenAsWord.hit,
                       g.leniency.toneTakenAsWord.all, pass: nil)
                metric(L("そのうち声調の判定で止めた"), g.leniency.judgeStops.hit,
                       g.leniency.judgeStops.all, pass: nil)
                metric(L("正しい読みで、声調の判定も合格にする"), g.leniency.rightKept.hit, g.leniency.rightKept.all,
                       pass: LabEvaluation.correctPass)
                Text(L("音声認識は言葉をよく使う形に寄せて聞くので、声調だけの違いを見逃すことがあります。復習では、認識が「その語」と聞いた時も声調の判定（厳しめの線）で確かめ、声調がはっきり違えばもう一度言ってもらいます。"))
                    .scaledFont(size: 12)
                    .foregroundStyle(Theme.muted)
                    .fixedSize(horizontal: false, vertical: true)
                // What the recognition's other candidates take back, and what they let through.
                Text(L("音声認識のほかの候補"))
                    .scaledFont(size: 13, weight: .semibold)
                    .padding(.top, 4)
                metric(L("1番目が別の語だった正しい読み → 候補で合格"), g.rescue.right.hit, g.rescue.right.all, pass: nil)
                metric(L("変えた声調 → 候補で合格（見逃し）"), g.rescue.tone.hit, g.rescue.tone.all, pass: nil)
                metric(L("変えた音 → 候補で合格（見逃し）"), g.rescue.sound.hit, g.rescue.sound.all, pass: nil)
                Text(L("音声認識は1番目の答えのほかに、確からしい順の候補を持っています。1番目が別の語でも、上位5つの候補にその語があれば、声調の判定（厳しめの線）で決めます。声調の判定は子音・母音の違いを聞けないので、変えた音の見逃しをここで数えます。"))
                    .scaledFont(size: 12)
                    .foregroundStyle(Theme.muted)
                    .fixedSize(horizontal: false, vertical: true)
                Text(L("音声認識なし（声調の判定だけ）"))
                    .scaledFont(size: 13, weight: .semibold)
                    .padding(.top, 4)
                metric(L("正しい読み → 合格"), g.without.right.hit, g.without.right.all, pass: LabEvaluation.correctPass)
                metric(L("変えた声調 → もう一度"), g.without.tone.hit, g.without.tone.all, pass: LabEvaluation.detectPass)
                // The same with the AI ear's tones, as a test build's review judges (only where the AI's model is).
                if g.earWithout.right.all + g.earWithout.tone.all > 0 {
                    Text(L("音声の AI も足すと（テスト版の復習と同じ）"))
                        .scaledFont(size: 13, weight: .semibold)
                        .padding(.top, 4)
                    if g.earWithRecognition.right.all + g.earWithRecognition.tone.all + g.earWithRecognition.sound.all > 0 {
                        Text(L("この iPhone の音声認識あり"))
                            .scaledFont(size: 12, weight: .semibold)
                        metric(L("正しい読み → 合格"), g.earWithRecognition.right.hit, g.earWithRecognition.right.all,
                               pass: LabEvaluation.correctPass)
                        metric(L("変えた声調 → もう一度"), g.earWithRecognition.tone.hit, g.earWithRecognition.tone.all,
                               pass: LabEvaluation.detectPass)
                        metric(L("変えた音 → もう一度"), g.earWithRecognition.sound.hit, g.earWithRecognition.sound.all,
                               pass: LabEvaluation.detectPass)
                    }
                    Text(L("音声認識なし（声調の判定と音声の AI）"))
                        .scaledFont(size: 12, weight: .semibold)
                    metric(L("正しい読み → 合格"), g.earWithout.right.hit, g.earWithout.right.all,
                           pass: LabEvaluation.correctPass)
                    metric(L("変えた声調 → もう一度"), g.earWithout.tone.hit, g.earWithout.tone.all,
                           pass: LabEvaluation.detectPass)
                    Text(L("テスト版の復習では、声の高さの判定に、中国語の音声で学習した AI が聞いた声調を足して決めます。AI がはっきり別の声調と聞いた音節は止め、高さの判定が迷った音節は AI が確かなら合格にします。"))
                        .scaledFont(size: 12)
                        .foregroundStyle(Theme.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
                // The same with each speaker's range from their other right readings, as the review now measures a
                // learner (`LearnerVoiceRange`), instead of their glide.
                Text(L("声の範囲を、その人のほかの正しい読みから取ると（声調の判定だけ）"))
                    .scaledFont(size: 13, weight: .semibold)
                    .padding(.top, 4)
                metric(L("正しい読み → 合格"), g.wordsRange.right.hit, g.wordsRange.right.all, pass: LabEvaluation.correctPass)
                metric(L("変えた声調 → もう一度"), g.wordsRange.tone.hit, g.wordsRange.tone.all, pass: LabEvaluation.detectPass)
                if let first = g.widthRatios.first, let last = g.widthRatios.last {
                    let mid = g.widthRatios[g.widthRatios.count / 2]
                    Text(L("話した語の範囲の幅 ÷「あー」の範囲の幅：中央値 \(String(format: "%.2f", mid))（\(String(format: "%.2f", first))〜\(String(format: "%.2f", last))、\(g.widthRatios.count)人）"))
                        .scaledFont(size: 12, monospacedDigit: true)
                        .foregroundStyle(Theme.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Text(L("復習は、答えた語が10語たまると、その声の範囲で声調を判定します（それまでは「あー」の範囲）。判定が台湾の人を学んだ時と同じ測り方です。"))
                    .scaledFont(size: 12)
                    .foregroundStyle(Theme.muted)
                    .fixedSize(horizontal: false, vertical: true)
                let pending = store.takes.filter(\.needsRecognition).count
                if pending > 0 {
                    Text(L("音声認識をまだ通していない録音：\(pending)回（「認識」のタブで通すと、上の段に入ります）"))
                        .scaledFont(size: 12)
                        .foregroundStyle(Theme.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Text(L("参考：台湾の人 325 人の声で作った見本（認識なし・1語ずつ）では、正しい読み 98%・声調を1つ変えた語 88%"))
                    .scaledFont(size: 12)
                    .foregroundStyle(Theme.muted)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                ProgressView()
            }
        }
        .coachCard()
    }

    /// The recordings the pass line got wrong, with what it decided and the tone judge's chance on each syllable.
    @ViewBuilder
    private var gateMissesCard: some View {
        if let misses = gate?.misses, !misses.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                Text(L("合格ラインが外れた録音"))
                    .scaledFont(size: 15, weight: .bold)
                ForEach(misses) { m in
                    NavigationLink(value: m.take.id) {
                        VStack(alignment: .leading, spacing: 2) {
                            LabTakeRow(take: m.take)
                            Text(verbatim: Self.missLine(m))
                                .scaledFont(size: 12)
                                .foregroundStyle(Theme.muted)
                            if !m.chances.isEmpty {
                                Text(verbatim: m.chances.map { String(format: "%.2f", $0) }.joined(separator: "  "))
                                    .scaledFont(size: 12, monospacedDigit: true)
                                    .foregroundStyle(Theme.muted)
                            }
                        }
                    }
                    Divider().overlay(Theme.border)
                }
            }
            .coachCard()
        }
    }

    static func missLine(_ m: GateLab.Miss) -> String {
        (m.recognition ? L("認識あり") : L("認識なし")) + " · " + gateLine(m.reason)
    }

    static func gateLine(_ reason: SpeakGate.Reason) -> String {
        switch reason {
        case .passed: L("合格にした")
        case .notHeard: L("声が聞き取れませんでした")
        case .otherWord(let text, _, _): L("「\(text)」に聞こえました")
        case .pitch(let k): L("\(k + 1)音節目の声調で止めた")
        }
    }

    private func evaluateBreath() async {
        let takes = store.takes
        let audio: @Sendable (UUID) -> [Float]? = { id in
            (try? Data(contentsOf: LabStore.audioURL(id))).flatMap(AudioSamples.decode)
        }
        breath = await Task.detached(priority: .utility) { BreathLab.evaluate(takes, audio: audio) }.value
    }

    /// The breath check on the natives: aspirated heard as aspirated, unaspirated as not, and the natives' own line.
    private var breathCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(L("子音（息の強さ）"))
                .scaledFont(size: 15, weight: .bold)
            Text(L("息から声までの時間で、有気音（p t k q ch c）と無気音（b d g j zh z）を見分けます。ネイティブの正しい読みで、息の直しが出ないかを確かめます。"))
                .scaledFont(size: 12)
                .foregroundStyle(Theme.muted)
                .fixedSize(horizontal: false, vertical: true)
            if let b = breath {
                metric(L("有気音 → 息が足りていると判定"), b.aspiratedNoFix, b.aspirated.count, pass: LabEvaluation.correctPass)
                metric(L("無気音 → 息が強すぎないと判定"), b.unaspiratedNoFix, b.unaspirated.count, pass: LabEvaluation.correctPass)
                if let a = BreathLab.Report.median(b.aspirated), let u = BreathLab.Report.median(b.unaspirated) {
                    Text(L("ネイティブの中央値：有気 \(Int((a * 1000).rounded())) ms・無気 \(Int((u * 1000).rounded())) ms"))
                        .scaledFont(size: 12, monospacedDigit: true)
                        .foregroundStyle(Theme.muted)
                }
                if let line = b.bestLine {
                    Text(L("ネイティブをいちばんよく分ける境目：\(Int((line * 1000).rounded())) ms（今は \(Int((ConsonantMeasure.aspirationLine * 1000).rounded())) ms）"))
                        .scaledFont(size: 12, weight: .semibold, monospacedDigit: true)
                        .foregroundStyle(Theme.primaryInk)
                        .fixedSize(horizontal: false, vertical: true)
                }
            } else {
                ProgressView()
            }
        }
        .coachCard()
    }

    private func summaryCard(_ ref: LabReference) -> some View {
        let s = summaries[ref] ?? LabSummary()
        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(Self.title(ref))
                    .scaledFont(size: 15, weight: .bold)
                Spacer()
                switch s.passes {
                case .some(true):
                    Text(L("合格")).scaledFont(size: 13, weight: .heavy).foregroundStyle(Theme.ok)
                case .some(false):
                    Text(L("未達")).scaledFont(size: 13, weight: .heavy).foregroundStyle(Theme.destructive)
                case .none:
                    Text(L("データ不足")).scaledFont(size: 13, weight: .semibold).foregroundStyle(Theme.muted)
                }
            }
            Text(Self.explain(ref))
                .scaledFont(size: 12)
                .foregroundStyle(Theme.muted)
                .fixedSize(horizontal: false, vertical: true)
            metric(L("正しい読み → 範囲内"), s.correctInRange, s.correct, pass: LabEvaluation.correctPass)
            metric(L("正しい読み → 全音節が範囲内"), s.correctEverySyllable, s.correct, pass: nil)
            metric(L("変えた声調 → 見つけた"), s.wrongDetected, s.wrong, pass: LabEvaluation.detectPass)
            metric(L("変えた声調 → 場所も当てた"), s.wrongLocated, s.wrong, pass: nil)
            metric(L("変えた声調 → 65点未満（違う）"), s.wrongStrong, s.wrong, pass: nil)
            if s.unjudged > 0 {
                Text(L("比べる手本が無かった録音：\(s.unjudged)回"))
                    .scaledFont(size: 12)
                    .foregroundStyle(Theme.muted)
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

    private var missesCard: some View {
        let misses = results.filter { $0.missed(reference) }
        return VStack(alignment: .leading, spacing: 8) {
            Text(L("外れた録音"))
                .scaledFont(size: 15, weight: .bold)
            Picker("", selection: $reference) {
                ForEach(LabReference.allCases) { Text(Self.short($0)).tag($0) }
            }
            .pickerStyle(.segmented)
            if misses.isEmpty {
                Text(L("ありません"))
                    .scaledFont(size: 13)
                    .foregroundStyle(Theme.muted)
            }
            ForEach(misses) { r in
                NavigationLink(value: r.id) {
                    HStack {
                        LabTakeRow(take: r.take)
                        if let v = r.verdicts[reference] {
                            Text(verbatim: "\(v.score.total)")
                                .scaledFont(size: 15, weight: .heavy, monospacedDigit: true)
                                .foregroundStyle(ProsodyChartView.color(v.score.total))
                        }
                    }
                }
                Divider().overlay(Theme.border)
            }
        }
        .coachCard()
    }

    private func evaluate() async {
        let takes = store.takes, bands = aiBands
        let out = await Task.detached(priority: .userInitiated) { LabEvaluation.evaluate(takes, aiBands: bands) }.value
        results = out.results
        summaries = out.summaries
    }

    private func measureAI() {
        measuring = true
        progress = 0
        Task {
            defer { measuring = false }
            for h in headwords {
                progress += 1
                guard aiBands[h] == nil,
                      let t = store.takes.first(where: { $0.headword == h }),
                      let tones = WordTones.make(headword: h, zhuyin: t.zhuyin, pinyin: nil),
                      let ref = await NativeReferenceLoader.fromAIVoice(tones) else { continue }
                aiBands[h] = ref.band
            }
        }
    }

    static func title(_ ref: LabReference) -> String {
        switch ref {
        case .otherSpeakers: L("ほかのネイティブと比べる")
        case .sameSpeaker: L("同じ人の別の録音と比べる")
        case .aiVoice: L("AI 音声と比べる")
        }
    }

    static func short(_ ref: LabReference) -> String {
        switch ref {
        case .otherSpeakers: L("ほかの人")
        case .sameSpeaker: L("同じ人")
        case .aiVoice: L("AI 音声")
        }
    }

    static func explain(_ ref: LabReference) -> String {
        switch ref {
        case .otherSpeakers: L("学習者が実際に受ける判定です。判定する人の録音は手本に入れません。")
        case .sameSpeaker: L("測り方そのものの確認です（同じ声・同じ物差し）。")
        case .aiVoice: L("ネイティブの録音がまだ無い単語で、学習者が受ける判定です。")
        }
    }
}

// MARK: - Recognition

private struct LabRecognitionTab: View {
    let store: LabStore
    @State private var support: [String] = []
    @State private var running = false

    private var pending: [LabTake] { store.takes.filter(\.needsRecognition) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                VStack(alignment: .leading, spacing: 6) {
                    Text(L("この iPhone の音声認識（端末の中だけ）"))
                        .scaledFont(size: 15, weight: .bold)
                    ForEach(support, id: \.self) { line in
                        Text(verbatim: line)
                            .scaledFont(size: 12, monospacedDigit: true)
                            .foregroundStyle(Theme.muted)
                    }
                    Button(action: runAll) {
                        HStack {
                            if running { ProgressView() }
                            Text(L("まだ認識していない録音を認識する（\(pending.count)回）"))
                                .scaledFont(size: 14, weight: .semibold)
                        }
                    }
                    .disabled(running || pending.isEmpty)
                }
                .coachCard()
                summaryCard
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(store.takes.reversed()) { t in
                        NavigationLink(value: t.id) { LabTakeRow(take: t) }
                        Divider().overlay(Theme.border)
                    }
                }
                .coachCard()
            }
            .padding(16)
        }
        .task { support = await WordRecognizer.support() }
    }

    private var summaryCard: some View {
        let heard = store.takes.filter { ($0.heardBy ?? "—") != "—" }
        let rights = heard.filter(\.isCorrect), changed = heard.filter { !$0.isCorrect && !$0.isSoundChange }
        let sounds = heard.filter(\.isSoundChange)
        let rightHit = rights.filter { WordRecognizer.matches($0.heard ?? "", headword: $0.headword) }.count
        let changedHit = changed.filter { WordRecognizer.matches($0.heard ?? "", headword: $0.headword) }.count
        // A changed consonant or vowel should not pass as the word: the share the recognizer did not take for it.
        let soundCaught = sounds.filter { !WordRecognizer.matches($0.heard ?? "", headword: $0.headword) }.count
        return VStack(alignment: .leading, spacing: 8) {
            row(L("正しい読み → その単語と認識"), rightHit, rights.count)
            row(L("変えた声調 → それでもその単語と認識"), changedHit, changed.count)
            if !sounds.isEmpty {
                row(L("変えた音 → その単語と認識しなかった"), soundCaught, sounds.count)
            }
            Text(L("音声認識は「どの言葉に聞こえるか」を確かめます。復習の合格ラインでは、認識が別の声調を聞いた時と、認識が無い時に、台湾の人の声から学んだ声調の判定を使います（「精度」のタブ）。"))
                .scaledFont(size: 12)
                .foregroundStyle(Theme.muted)
                .fixedSize(horizontal: false, vertical: true)
        }
        .coachCard()
    }

    private func row(_ title: String, _ hit: Int, _ all: Int) -> some View {
        HStack {
            Text(title).scaledFont(size: 13)
            Spacer()
            Text(verbatim: "\(hit)/\(all)").scaledFont(size: 13, monospacedDigit: true).foregroundStyle(Theme.muted)
            Text(verbatim: all > 0 ? "\(Int((Double(hit) / Double(all) * 100).rounded()))%" : "—")
                .scaledFont(size: 14, weight: .bold, monospacedDigit: true)
                .frame(minWidth: 48, alignment: .trailing)
        }
    }

    private func runAll() {
        running = true
        Task {
            defer { running = false }
            for t in pending { await LabRecognition.run(t.id, store: store) }
        }
    }
}

/// Runs the phone's recognition on one saved recording and keeps what it heard ("—" when no engine could).
@MainActor
enum LabRecognition {
    static func run(_ id: UUID, store: LabStore) async {
        guard await WordRecognizer.authorize() else { return }
        let url = LabStore.audioURL(id)
        let heard = await Task.detached(priority: .utility) { await WordRecognizer.recognize(url) }.value
        guard var take = store.takes.first(where: { $0.id == id }) else { return }
        take.heard = heard?.text ?? ""
        take.heardBy = heard?.engine ?? "—"
        take.heardAlternatives = heard?.alternatives ?? []
        store.update(take)
    }
}

// MARK: - Export

private struct LabExportTab: View {
    let store: LabStore
    @AppStorage("pron.native.speaker") private var speaker = "A"
    @State private var file: URL?
    @State private var making = false
    @State private var confirmDelete = false

    @State private var sentences = LabSentenceStore.shared

    var body: some View {
        let takes = store.takes
        let speakers = Set(takes.map(\.speaker)).count, words = Set(takes.map(\.headword)).count
        let said = sentences.takes
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                VStack(alignment: .leading, spacing: 10) {
                    Text(L("\(speakers)人・\(words)語・\(takes.count)回（正しく \(takes.filter(\.isCorrect).count)・変えて \(takes.filter { !$0.isCorrect }.count)）"))
                        .scaledFont(size: 15, weight: .bold, monospacedDigit: true)
                    if !said.isEmpty {
                        Text(L("文：\(said.count)回（ネイティブ \(said.filter { $0.role == .native }.count)・学習者 \(said.filter { $0.role == .learner }.count)）・採点 \(sentences.ratings.count)件"))
                            .scaledFont(size: 14, weight: .semibold, monospacedDigit: true)
                    }
                    Text(L("ラボの録音は、この iPhone の中だけにあります。アプリを消すと消えるので、書き出して保管してください。書き出したファイルをチャットに添付すると、判定の調整に使えます。"))
                        .scaledFont(size: 12)
                        .foregroundStyle(Theme.muted)
                        .fixedSize(horizontal: false, vertical: true)
                    HStack(spacing: 10) {
                        button(L("数値だけ"), audio: false)
                        button(L("音声も"), audio: true)
                    }
                    if let file {
                        ShareLink(item: file) {
                            Label(L("共有する"), systemImage: "square.and.arrow.up")
                                .scaledFont(size: 15, weight: .bold)
                                .foregroundStyle(.white)
                                .frame(maxWidth: .infinity, minHeight: 48)
                                .background(Theme.primary, in: Capsule())
                        }
                        Text(verbatim: file.lastPathComponent)
                            .scaledFont(size: 11)
                            .foregroundStyle(Theme.muted)
                    }
                }
                .coachCard()
                VStack(alignment: .leading, spacing: 8) {
                    Text(L("話す人が取り消したい時は、その人の録音をすべて消します。"))
                        .scaledFont(size: 12)
                        .foregroundStyle(Theme.muted)
                        .fixedSize(horizontal: false, vertical: true)
                    Button(role: .destructive) { confirmDelete = true } label: {
                        Text(L("「\(speaker)」の録音をすべて消す"))
                            .scaledFont(size: 14, weight: .semibold)
                    }
                    .disabled(!takes.contains { $0.speaker == speaker }
                              && !said.contains { $0.role == .native && $0.speaker == speaker }
                              && !sentences.ratings.contains { $0.rater == speaker })
                }
                .coachCard()
            }
            .padding(16)
        }
        .confirmationDialog(L("「\(speaker)」の録音をすべて消す"), isPresented: $confirmDelete, titleVisibility: .visible) {
            Button(L("消す"), role: .destructive) {
                store.removeSpeaker(speaker)
                sentences.removeSpeaker(speaker, role: .native)
                sentences.removeRater(speaker)
                NativeReferenceLoader.forgetAll()
                file = nil
            }
        }
    }

    private func button(_ title: String, audio: Bool) -> some View {
        Button {
            making = true
            file = nil
            Task {
                file = store.exportFile(includeAudio: audio)
                making = false
            }
        } label: {
            Text(title)
                .scaledFont(size: 14, weight: .bold)
                .foregroundStyle(Theme.primaryInk)
                .frame(maxWidth: .infinity, minHeight: 44)
                .background(Theme.primary.opacity(0.12), in: Capsule())
        }
        .buttonStyle(PressableStyle())
        .disabled(making || (store.takes.isEmpty && sentences.takes.isEmpty))
    }
}

// MARK: - Shared pieces

/// Plays recordings: one (from memory, a saved WAV or the AI voice's audio), or several one after another
/// (「聞き比べ」: the model, then the learner).
@MainActor
@Observable
final class LabPlayer {
    private var player: AVAudioPlayer?
    private var sequence: Task<Void, Never>?
    /// Which clip of a sequence is playing (nil: none).
    private(set) var playingIndex: Int?

    func play(samples: [Float]) { play(data: AudioSamples.wav(samples)) }

    func play(url: URL) {
        guard let data = try? Data(contentsOf: url) else { return }
        play(data: data)
    }

    /// `rate` below 1 plays slower with the same pitch (AVAudioPlayer keeps the pitch from 0.5 to 2).
    func play(data: Data, rate: Double = 1) {
        stop()
        _ = start(data, rate: rate)
    }

    /// Plays the clips in order with a short pause between them.
    func play(_ clips: [Data], gap: Double = 0.4) {
        stop()
        sequence = Task { @MainActor [weak self] in
            for (i, clip) in clips.enumerated() {
                guard let self, !Task.isCancelled else { return }
                self.playingIndex = i
                let length = self.start(clip)
                try? await Task.sleep(for: .seconds(length + gap))
            }
            self?.playingIndex = nil
        }
    }

    func stop() {
        sequence?.cancel()
        sequence = nil
        playingIndex = nil
        player?.stop()
        player = nil
    }

    /// Starts one clip and says how long it lasts.
    private func start(_ data: Data, rate: Double = 1) -> Double {
        player?.stop()
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .default)
        try? AVAudioSession.sharedInstance().setActive(true)
        player = try? AVAudioPlayer(data: data)
        if abs(rate - 1) > 0.001 {
            player?.enableRate = true
            player?.rate = Float(min(2, max(0.5, rate)))
        }
        player?.prepareToPlay()
        player?.play()
        return (player?.duration ?? 0) / max(0.5, min(2, rate))
    }
}

/// Which speaker codes have said yes to keeping their voice (asked once per code on this phone).
@MainActor
enum LabConsent {
    private static let key = "pron.lab.consent"

    static func all() -> Set<String> { Set(UserDefaults.standard.stringArray(forKey: key) ?? []) }

    static func set(_ on: Bool, for code: String) {
        var codes = all()
        if on { codes.insert(code) } else { codes.remove(code) }
        UserDefaults.standard.set(Array(codes).sorted(), forKey: key)
    }
}

/// A word to record and its reading.
struct NativePrompt: Identifiable {
    let tones: WordTones
    let zhuyin: String?
    let pinyin: String?
    var id: String { tones.headword }

    init(tones: WordTones, zhuyin: String?, pinyin: String?) {
        self.tones = tones
        self.zhuyin = zhuyin
        self.pinyin = pinyin
    }

    /// Every pair of the four tones, the neutral tone after each, the four tones alone, and a few longer words — common
    /// nouns, readings from the Ministry of Education's dictionary (Taiwan).
    static let bundled: [NativePrompt] = [
        ("書", "ㄕㄨ"), ("茶", "ㄔㄚˊ"), ("水", "ㄕㄨㄟˇ"), ("菜", "ㄘㄞˋ"), // l10n-ignore
        ("飛機", "ㄈㄟ ㄐㄧ"), ("中文", "ㄓㄨㄥ ㄨㄣˊ"), ("鉛筆", "ㄑㄧㄢ ㄅㄧˇ"), ("音樂", "ㄧㄣ ㄩㄝˋ"), // l10n-ignore
        ("時間", "ㄕˊ ㄐㄧㄢ"), ("銀行", "ㄧㄣˊ ㄏㄤˊ"), ("牛奶", "ㄋㄧㄡˊ ㄋㄞˇ"), ("學校", "ㄒㄩㄝˊ ㄒㄧㄠˋ"), // l10n-ignore
        ("老師", "ㄌㄠˇ ㄕ"), ("小孩", "ㄒㄧㄠˇ ㄏㄞˊ"), ("雨傘", "ㄩˇ ㄙㄢˇ"), ("考試", "ㄎㄠˇ ㄕˋ"), // l10n-ignore
        ("麵包", "ㄇㄧㄢˋ ㄅㄠ"), ("地圖", "ㄉㄧˋ ㄊㄨˊ"), ("電腦", "ㄉㄧㄢˋ ㄋㄠˇ"), ("電視", "ㄉㄧㄢˋ ㄕˋ"), // l10n-ignore
        ("桌子", "ㄓㄨㄛ ˙ㄗ"), ("房子", "ㄈㄤˊ ˙ㄗ"), ("椅子", "ㄧˇ ˙ㄗ"), ("筷子", "ㄎㄨㄞˋ ˙ㄗ"), // l10n-ignore
        ("捷運站", "ㄐㄧㄝˊ ㄩㄣˋ ㄓㄢˋ"), ("珍珠奶茶", "ㄓㄣ ㄓㄨ ㄋㄞˇ ㄔㄚˊ"), // l10n-ignore
        ("便利商店", "ㄅㄧㄢˋ ㄌㄧˋ ㄕㄤ ㄉㄧㄢˋ"), // l10n-ignore
    ].compactMap { pair in
        WordTones.make(headword: pair.0, zhuyin: pair.1, pinyin: nil).map { NativePrompt(tones: $0, zhuyin: pair.1, pinyin: nil) }
    }

    /// Short everyday sentences (eight characters at most, no punctuation), for the sentence goal of 2026-12-07: the
    /// same sentences read by natives and by learners give the lab the rhythm and the pitch of a sentence to compare
    /// (`tools/pronunciation-lab/sentence_norms.py`). They cover the particles said light (了 嗎 的 吧 們), 3 + 3 and
    /// longer chains, 一 and 不, a question with 嗎 and one without. Written for the lab; readings from the Ministry of
    /// Education's dictionary; not yet checked by a Taiwanese speaker (a native reading them will say if one is odd).
    static let sentences: [NativePrompt] = [
        ("我今天很忙", "ㄨㄛˇ ㄐㄧㄣ ㄊㄧㄢ ㄏㄣˇ ㄇㄤˊ"), ("你吃飯了嗎", "ㄋㄧˇ ㄔ ㄈㄢˋ ˙ㄌㄜ ˙ㄇㄚ"), // l10n-ignore
        ("這是我的書", "ㄓㄜˋ ㄕˋ ㄨㄛˇ ˙ㄉㄜ ㄕㄨ"), ("我想喝咖啡", "ㄨㄛˇ ㄒㄧㄤˇ ㄏㄜ ㄎㄚ ㄈㄟ"), // l10n-ignore
        ("明天會下雨嗎", "ㄇㄧㄥˊ ㄊㄧㄢ ㄏㄨㄟˋ ㄒㄧㄚˋ ㄩˇ ˙ㄇㄚ"), ("我不太喜歡吃辣", "ㄨㄛˇ ㄅㄨˋ ㄊㄞˋ ㄒㄧˇ ㄏㄨㄢ ㄔ ㄌㄚˋ"), // l10n-ignore
        ("我們一起去吧", "ㄨㄛˇ ˙ㄇㄣ ㄧ ㄑㄧˇ ㄑㄩˋ ˙ㄅㄚ"), ("老闆你好", "ㄌㄠˇ ㄅㄢˇ ㄋㄧˇ ㄏㄠˇ"), // l10n-ignore
        ("請問廁所在哪裡", "ㄑㄧㄥˇ ㄨㄣˋ ㄘㄜˋ ㄙㄨㄛˇ ㄗㄞˋ ㄋㄚˇ ㄌㄧˇ"), ("我已經到了", "ㄨㄛˇ ㄧˇ ㄐㄧㄥ ㄉㄠˋ ˙ㄌㄜ"), // l10n-ignore
        ("你要不要一起來", "ㄋㄧˇ ㄧㄠˋ ㄅㄨˋ ㄧㄠˋ ㄧ ㄑㄧˇ ㄌㄞˊ"), ("天氣越來越冷了", "ㄊㄧㄢ ㄑㄧˋ ㄩㄝˋ ㄌㄞˊ ㄩㄝˋ ㄌㄥˇ ˙ㄌㄜ"), // l10n-ignore
        ("我覺得很好吃", "ㄨㄛˇ ㄐㄩㄝˊ ˙ㄉㄜ ㄏㄣˇ ㄏㄠˇ ㄔ"), ("星期六去看電影", "ㄒㄧㄥ ㄑㄧˊ ㄌㄧㄡˋ ㄑㄩˋ ㄎㄢˋ ㄉㄧㄢˋ ㄧㄥˇ"), // l10n-ignore
        ("你住在哪裡", "ㄋㄧˇ ㄓㄨˋ ㄗㄞˋ ㄋㄚˇ ㄌㄧˇ"), ("我等一下再打給你", "ㄨㄛˇ ㄉㄥˇ ㄧ ㄒㄧㄚˋ ㄗㄞˋ ㄉㄚˇ ㄍㄟˇ ㄋㄧˇ"), // l10n-ignore
        ("這家店很有名", "ㄓㄜˋ ㄐㄧㄚ ㄉㄧㄢˋ ㄏㄣˇ ㄧㄡˇ ㄇㄧㄥˊ"), ("我們明天見", "ㄨㄛˇ ˙ㄇㄣ ㄇㄧㄥˊ ㄊㄧㄢ ㄐㄧㄢˋ"), // l10n-ignore
        ("你可以說慢一點嗎", "ㄋㄧˇ ㄎㄜˇ ㄧˇ ㄕㄨㄛ ㄇㄢˋ ㄧ ㄉㄧㄢˇ ˙ㄇㄚ"), ("好久不見", "ㄏㄠˇ ㄐㄧㄡˇ ㄅㄨˋ ㄐㄧㄢˋ"), // l10n-ignore
    ].compactMap { pair in
        WordTones.make(headword: pair.0, zhuyin: pair.1, pinyin: nil).map { NativePrompt(tones: $0, zhuyin: pair.1, pinyin: nil) }
    }
}

/// Each native speaker's range on the developer's phone, by their code.
@MainActor
enum NativeSpeakerRanges {
    private static let key = "pron.native.ranges"

    static func all() -> [String: SpeakerRange] {
        guard let data = UserDefaults.standard.data(forKey: key),
              let saved = try? JSONDecoder().decode([String: SpeakerRange].self, from: data) else { return [:] }
        return saved
    }

    static func save(_ range: SpeakerRange, for code: String) {
        var saved = all()
        saved[code] = range
        if let data = try? JSONEncoder().encode(saved) { UserDefaults.standard.set(data, forKey: key) }
    }
}
