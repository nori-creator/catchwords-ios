import SwiftUI

/// 段4「復習で発音」の試作 (developers only until integration): eight items from your own words — say the word from its
/// photo, say one of its usage formulas, and pick the tone you heard (`ReviewSpeak`). Every spoken try is judged as
/// 発音でキャッチ (`SpeakJudge`). The review schedule does not change here.
struct ReviewSpeakView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(DexStore.self) private var dex
    @State private var recorder = VoiceRecorder()
    @State private var range: SpeakerRange? = LearnerVoiceRange.current
    @State private var items: [ReviewSpeak.Item] = []
    @State private var index = 0
    @State private var started = false
    @State private var results: [String: ItemResult] = [:]

    struct ItemResult: Equatable {
        var ok: Bool
        var score: Int?
        /// The best try's elements of the hexagon and its first thing to fix (the summary's averages and 「いちばん多かった
        /// 直す所」), with the word it was said on.
        var elements: [PronunciationSkill: Int] = [:]
        var issue: SpeakIssue? = nil
        var word: WordTones? = nil
        /// The breath measured on the issue's syllable (its consonant's letter for the fix).
        var breath: ConsonantScore.Breath? = nil
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if range == nil {
                        VoiceRangeCard(recorder: recorder, hasRange: false) { measured in
                            LearnerVoiceRange.save(measured)
                            range = measured
                        } onCancel: {}
                    } else if !started {
                        intro
                    } else if index >= items.count {
                        summary
                    } else if let range {
                        current(items[index], range: range)
                    }
                }
                .padding(16)
            }
            .background(Theme.background.ignoresSafeArea())
            .navigationTitle(L("復習で発音"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button(L("閉じる")) { dismiss() }
                }
            }
        }
        .onDisappear { recorder.cancel() }
    }

    @ViewBuilder
    private func current(_ item: ReviewSpeak.Item, range: SpeakerRange) -> some View {
        header(item)
        switch item.kind {
        case .listen:
            if let q = item.listening {
                ReviewListenItem(question: q) { ok in finish(item, ItemResult(ok: ok, score: nil)) }
                    .id(item.id)
            }
        case .sayWord, .sayChunk:
            ReviewSpeakItem(item: item, recorder: recorder, range: range) { result in finish(item, result) }
                .id(item.id)
        }
    }

    private func header(_ item: ReviewSpeak.Item) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(verbatim: "\(index + 1) / \(items.count)")
                    .scaledFont(size: 14, weight: .bold, monospacedDigit: true)
                    .foregroundStyle(Theme.muted)
                Spacer()
                Label(Self.kindName(item.kind), systemImage: Self.kindIcon(item.kind))
                    .scaledFont(size: 13, weight: .semibold)
                    .foregroundStyle(Theme.primaryInk)
            }
            ProgressView(value: Double(index), total: Double(max(1, items.count)))
                .tint(Theme.primary)
        }
    }

    static func kindName(_ kind: ReviewSpeak.Kind) -> String {
        switch kind {
        case .sayWord: L("写真を見て言う")
        case .sayChunk: L("使い方を言う")
        case .listen: L("聞き分け")
        }
    }

    static func kindIcon(_ kind: ReviewSpeak.Kind) -> String {
        switch kind {
        case .sayWord: "photo"
        case .sayChunk: "text.bubble"
        case .listen: "ear"
        }
    }

    // MARK: Intro and summary

    private var intro: some View {
        let words = Self.sources(dex)
        return VStack(alignment: .leading, spacing: 12) {
            Text(L("復習で発音（試作）"))
                .scaledFont(size: 20, weight: .heavy)
                .foregroundStyle(Theme.foreground)
            Text(L("あなたの単語で 8 問。写真を見て言う・使い方を言う・聞き分けを混ぜて出します。復習の予定は変わりません。"))
                .scaledFont(size: 14)
                .foregroundStyle(Theme.muted)
                .fixedSize(horizontal: false, vertical: true)
            if words.isEmpty {
                Text(L("言える単語がまだありません。写真と読みのある単語を撮ってから試してください。"))
                    .scaledFont(size: 13, weight: .semibold)
                    .foregroundStyle(Theme.destructive)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Button {
                begin(words)
            } label: {
                Text(L("始める"))
                    .scaledFont(size: 16, weight: .bold)
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity, minHeight: 50)
                    .background(Theme.primary, in: Capsule())
            }
            .buttonStyle(PressableStyle())
            .disabled(words.isEmpty)
            .accessibilityIdentifier("reviewSpeak.start")
        }
        .coachCard()
    }

    private var summary: some View {
        let right = items.filter { results[$0.id]?.ok == true }.count
        let spoken = items.compactMap { results[$0.id] }.filter { $0.score != nil }
        return VStack(alignment: .leading, spacing: 14) {
            Text(L("\(right) / \(items.count) 問できました"))
                .scaledFont(size: 22, weight: .heavy)
                .foregroundStyle(Theme.foreground)
            if !spoken.isEmpty {
                ReviewSpeakSummary(results: spoken)
            }
            Text(L("単語ごとの点"))
                .scaledFont(size: 15, weight: .bold)
                .foregroundStyle(Theme.foreground)
            ForEach(items) { item in
                summaryRow(item)
            }
            Button {
                begin(Self.sources(dex))
            } label: {
                Text(L("もう一度"))
                    .scaledFont(size: 16, weight: .bold)
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity, minHeight: 50)
                    .background(Theme.primary, in: Capsule())
            }
            .buttonStyle(PressableStyle())
        }
        .coachCard()
    }

    private func summaryRow(_ item: ReviewSpeak.Item) -> some View {
        let result = results[item.id]
        let label = item.spoken?.text ?? item.listening?.correct.text ?? ""
        return HStack(spacing: 10) {
            Image(systemName: result?.ok == true ? "checkmark.circle.fill" : "xmark.circle.fill")
                .foregroundStyle(result?.ok == true ? Theme.ok : Theme.destructive)
            Text(verbatim: label)
                .scaledFont(size: 17, weight: .bold)
                .foregroundStyle(Theme.foreground)
            Text(Self.kindName(item.kind))
                .scaledFont(size: 12)
                .foregroundStyle(Theme.muted)
            Spacer()
            if let score = result?.score {
                Text(L("\(score)点"))
                    .scaledFont(size: 14, weight: .bold, monospacedDigit: true)
                    .foregroundStyle(Theme.muted)
            }
        }
    }

    // MARK: Actions

    private func begin(_ words: [ReviewSpeak.Source]) {
        var rng = SystemRandomNumberGenerator()
        items = ReviewSpeak.session(words, natives: LabStore.shared.takes, stats: ListeningRecords.current, using: &rng)
        results = [:]
        index = 0
        started = true
    }

    private func finish(_ item: ReviewSpeak.Item, _ result: ItemResult) {
        results[item.id] = result
        withAnimation(.easeOut(duration: 0.25)) { index += 1 }
    }

    /// Your Taiwan Mandarin words that can be said and judged: a picture, a reading with one tone per character.
    static func sources(_ dex: DexStore) -> [ReviewSpeak.Source] {
        let words = dex.stickers.filter { s in
            (s.word?.language ?? "zh-TW") == "zh-TW" && !s.id.hasPrefix("sample-") && dex.dexPicture(of: s) != nil
        }
        return words.prefix(300).compactMap { s -> ReviewSpeak.Source? in
            guard let w = s.word, WordTones.make(headword: w.headword, zhuyin: w.readingZhuyin, pinyin: w.pinyin) != nil else { return nil }
            let formulas: [UsageChunk] = w.extras?.usagePatterns?.map(\.chunk) ?? w.extras?.usageChunks ?? []
            return ReviewSpeak.Source(stickerId: s.id, headword: w.headword, zhuyin: w.readingZhuyin, pinyin: w.pinyin,
                                      meaning: ReaderLanguage.gloss(w.meaningJa),
                                      chunks: formulas.compactMap(ReviewSpeak.speakable),
                                      dueAt: dex.reviews[s.id]?.dueAt)
        }
    }
}

// MARK: - Say the word / the formula

/// One spoken item (also the daily page's practice, with the word shown from the start).
struct ReviewSpeakItem: View {
    let item: ReviewSpeak.Item
    let recorder: VoiceRecorder
    let range: SpeakerRange
    /// Practice rather than recall: the word and its model are there before the first try.
    var showsWordFirst = false
    let onDone: (ReviewSpeakView.ItemResult) -> Void

    @Environment(DexStore.self) private var dex
    @State private var player = LabPlayer()
    @State private var reference: NativeReference?
    @State private var verdict: SpeakVerdict?
    @State private var best: SpeakVerdict?
    /// The score of the try before the one shown (「前回 n 点」).
    @State private var previous: Int?
    @State private var previousElements: [PronunciationSkill: Int]?
    @State private var judging = false
    @State private var hint = false
    @State private var problem: String?
    @State private var lastTake: [Float] = []
    /// ゴールデンボイス for the last try (only in memory).
    @State private var golden: [Float]?
    /// 復習 (not the daily practice): the pass line's check of the last try, the tries it counted, and the details sheet
    /// (owner 2026-12-06: 合格 / もう一度 / 不正解 and the score; the full feedback only on a tap).
    @State private var gate: SpeakGate.Check?
    @State private var used = 0
    @State private var details = false

    private var gated: Bool { !showsWordFirst }
    private var gateStep: SpeakGate.Step? { gate.map { SpeakGate.step($0, used: used) } }
    private var settled: Bool { gateStep == .next || gateStep == .wrong }

    private var tones: WordTones? {
        guard let s = item.spoken else { return nil }
        return WordTones.make(headword: s.text, zhuyin: s.zhuyin, pinyin: s.pinyin)
    }

    /// The word is shown before the first try only for a formula (saying it is the exercise) or after the hint.
    private var showsWord: Bool { showsWordFirst || item.kind == .sayChunk || hint || verdict != nil }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            prompt
            if gated, let gate, let gateStep {
                SpeakGateBadge(check: gate, step: gateStep, onDetails: gate.score == nil ? nil : { details = true })
            } else if let verdict, let tones {
                feedback(verdict, tones)
            }
            controls
        }
        .sheet(isPresented: $details) {
            if let verdict, let tones {
                SpeakFeedbackPage(verdict: verdict, word: tones, band: reference?.band, source: reference?.source,
                                  samples: lastTake, golden: Self.passed(verdict) ? nil : golden, previous: previous,
                                  previousElements: previousElements) { details = false }
            }
        }
        .task {
            if let tones { reference = await NativeReferenceLoader.load(tones) }
            if showsWordFirst || item.kind == .sayChunk { await playModel() }
        }
        .onDisappear { player.stop() }
    }

    // MARK: Prompt

    @ViewBuilder
    private var prompt: some View {
        VStack(spacing: 12) {
            if item.kind == .sayWord, let id = item.source?.stickerId, let s = dex.sticker(id: id) {
                let pic = dex.dexPicture(of: s)
                StickerImage(path: pic?.path, url: dex.url(for: pic?.path, preferThumb: false), contentMode: .fit)
                    .frame(height: 200)
                    .frame(maxWidth: .infinity)
            }
            Text(promptLine)
                .scaledFont(size: 16, weight: .bold)
                .foregroundStyle(Theme.foreground)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            if let s = item.spoken {
                if showsWord {
                    HStack(alignment: .hanCenter, spacing: 12) {
                        ZhuyinWordView(headword: s.text, zhuyin: s.zhuyin, size: 32, weight: .heavy, pinyin: s.pinyin,
                                       language: "zh-TW")
                        if showsWordFirst || item.kind == .sayChunk || verdict != nil { modelButton }
                    }
                } else {
                    Button(L("ヒントを見る")) { withAnimation(.easeOut(duration: 0.2)) { hint = true } }
                        .scaledFont(size: 14, weight: .semibold)
                }
            }
        }
        .frame(maxWidth: .infinity)
        .coachCard()
    }

    private var promptLine: String {
        switch item.kind {
        case .sayChunk:
            let meaning = item.phrase?.meaning ?? ""
            return meaning.isEmpty ? L("この使い方を言ってみましょう") : L("「\(meaning)」— この使い方を言ってみましょう")
        default:
            let meaning = item.source?.meaning ?? ""
            return meaning.isEmpty ? L("この物を中国語で言ってみましょう") : L("「\(meaning)」を中国語で言ってみましょう")
        }
    }

    private var modelButton: some View {
        Button { Task { await playModel() } } label: {
            Image(systemName: "speaker.wave.2.fill")
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(Theme.primaryInk)
                .frame(width: 44, height: 44)
                .background(Theme.primary.opacity(0.12), in: Circle())
        }
        .buttonStyle(PressableStyle(scale: 0.9))
        .accessibilityLabel(L("手本を聞く"))
    }

    private func playModel() async {
        guard let text = item.spoken?.text else { return }
        if let data = await SoundService.shared.pronunciationAudio(for: text) { player.play(data: data) }
    }

    private func feedback(_ verdict: SpeakVerdict, _ tones: WordTones) -> some View {
        SpeakFeedbackView(verdict: verdict, word: tones, band: reference?.band, source: reference?.source,
                          samples: lastTake, golden: Self.passed(verdict) ? nil : golden, previous: previous,
                          previousElements: previousElements, player: player)
    }

    // MARK: Result

    static func passed(_ v: SpeakVerdict) -> Bool {
        if case .caught = v.outcome { return true }
        return false
    }

    // MARK: Controls

    @ViewBuilder
    private var controls: some View {
        VStack(spacing: 12) {
            if let problem, !(gated && gate != nil) {
                Text(problem)
                    .scaledFont(size: 13, weight: .semibold)
                    .foregroundStyle(Theme.destructive)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if !settled {
            Button(action: toggle) {
                ZStack {
                    Circle().fill(recorder.phase == .recording ? Theme.destructive : Theme.primary)
                    if judging {
                        ProgressView().tint(.white)
                    } else {
                        Image(systemName: recorder.phase == .recording ? "stop.fill" : "mic.fill")
                            .font(.system(size: 28, weight: .semibold))
                            .foregroundStyle(.white)
                    }
                }
                .frame(width: 76, height: 76)
                .shadow(color: Theme.primary.opacity(0.3), radius: 10, y: 4)
            }
            .buttonStyle(PressableStyle(scale: 0.92))
            .disabled(judging || reference == nil)
            .accessibilityLabel(recorder.phase == .recording ? L("止める") : L("話す"))
            .accessibilityIdentifier("reviewSpeak.mic")
            Text(verdict == nil ? L("マイクを押して言ってみましょう") : gated ? L("もう一度言ってみましょう") : L("もう一度言うこともできます"))
                .scaledFont(size: 13)
                .foregroundStyle(Theme.muted)
            }
            if gated, settled {
                Button { done() } label: {
                    Text(L("次へ"))
                        .scaledFont(size: 16, weight: .bold)
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity, minHeight: 50)
                        .background(Theme.primary, in: Capsule())
                }
                .buttonStyle(PressableStyle())
                .accessibilityIdentifier("reviewSpeak.next")
            } else if !gated, verdict != nil || problem != nil {
                Button(L("次へ")) { done() }
                    .scaledFont(size: 16, weight: .bold)
                    .accessibilityIdentifier("reviewSpeak.next")
            } else {
                Button(L("言えない")) { done() }
                    .scaledFont(size: 14, weight: .semibold)
                    .foregroundStyle(Theme.muted)
            }
        }
        .frame(maxWidth: .infinity)
    }

    private func done() {
        recorder.cancel()
        player.stop()
        let ok = gated ? (gate?.passed ?? false) : (best.map(Self.passed) ?? false)
        let issue = best?.diagnosis?.issues.first
        let breath = issue?.syllable.flatMap { best?.breaths[safe: $0] }
        onDone(ReviewSpeakView.ItemResult(ok: ok, score: best?.score?.total, elements: best?.diagnosis?.elements ?? [:],
                                          issue: issue, word: tones, breath: breath))
    }

    private func toggle() {
        if recorder.phase == .recording {
            recorder.stop()
            return
        }
        player.stop()
        problem = nil
        Task {
            guard await VoiceRecorder.requestPermission() else {
                problem = L("マイクの使用が許可されていません。設定でマイクをオンにすると、発音をチェックできます。")
                return
            }
            do {
                try recorder.start { samples in judge(samples) }
            } catch {
                problem = L("うまく聞き取れませんでした。静かな所で、少し大きな声ではっきり言ってみてください。")
            }
        }
    }

    private func judge(_ samples: [Float]) {
        guard let tones, let band = reference?.band else { return }
        let range = self.range
        lastTake = samples
        golden = nil
        judging = true
        Task {
            let v = await SpeakJudge.judge(samples, word: tones, range: range, band: band)
            judging = false
            let check = gated ? SpeakGate.check(v, word: tones) : nil
            if let check { withAnimation(.easeOut(duration: 0.25)) { gate = check } }
            guard let score = v.score else {
                problem = L("うまく聞き取れませんでした。静かな所で、少し大きな声ではっきり言ってみてください。")
                Haptics.warning()
                return
            }
            if let check, check.countsAsTry { used += 1 }
            PronunciationHistory.add(tones, verdict: v, source: gated ? .review : .daily, gate: check)
            previous = verdict?.score?.total
            previousElements = verdict?.diagnosis?.elements
            withAnimation(.easeOut(duration: 0.3)) { verdict = v }
            if let check {
                if (best?.score?.total ?? -1) < score.total || check.passed { best = v }
                switch SpeakGate.step(check, used: used) {
                case .next: Haptics.success()
                case .again: Haptics.selection()
                case .wrong: Haptics.warning()
                }
            } else {
                if (best?.score?.total ?? -1) < score.total || (Self.passed(v) && !(best.map(Self.passed) ?? false)) { best = v }
                if Self.passed(v) { Haptics.success() } else { Haptics.selection() }
            }
            if !Self.passed(v), let raw = v.raw {
                let made = await Task.detached(priority: .userInitiated) {
                    GoldenVoice.make(samples, take: raw, band: band, range: range)
                }.value
                if lastTake == samples { golden = made }
            }
        }
    }
}

// MARK: - Listening item

private struct ReviewListenItem: View {
    let question: ListeningDrill.Question
    let onDone: (Bool) -> Void

    @State private var player = LabPlayer()
    @State private var audio = ListeningAudio()
    @State private var chosen: Int?

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(spacing: 10) {
                Button { Task { await play(question.answer) } } label: {
                    Image(systemName: "speaker.wave.2.fill")
                        .font(.system(size: 30, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(width: 84, height: 84)
                        .background(Theme.primary, in: Circle())
                }
                .buttonStyle(PressableStyle(scale: 0.92))
                .accessibilityLabel(L("もう一度聞く"))
                Text(L("聞こえたのはどれ？"))
                    .scaledFont(size: 14, weight: .semibold)
                    .foregroundStyle(Theme.muted)
            }
            .frame(maxWidth: .infinity)
            HStack(spacing: 12) {
                ForEach(Array(question.choices.enumerated()), id: \.offset) { i, c in
                    choice(i, c)
                }
            }
            if let chosen {
                let ok = chosen == question.answer
                let c = question.correct
                Text(ok ? L("正解！") : L("聞こえたのは「\(c.text) \(c.pinyin)」（\(ToneLabel.names(c.tones))）でした"))
                    .scaledFont(size: 15, weight: .bold)
                    .foregroundStyle(ok ? Theme.ok : Theme.foreground)
                    .fixedSize(horizontal: false, vertical: true)
                Button {
                    player.stop()
                    onDone(ok)
                } label: {
                    Text(L("次へ"))
                        .scaledFont(size: 16, weight: .bold)
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity, minHeight: 50)
                        .background(Theme.primary, in: Capsule())
                }
                .buttonStyle(PressableStyle())
            }
            if case .reference = question.voice {
                ReferenceVoiceCredit()
            }
        }
        .coachCard()
        .task { await play(question.answer) }
        .onDisappear { player.stop() }
    }

    private func choice(_ i: Int, _ c: ListeningDrill.Choice) -> some View {
        let answered = chosen != nil
        let tint: Color = !answered ? Theme.border : i == question.answer ? Theme.ok : i == chosen ? Theme.destructive : Theme.border
        return Button {
            guard chosen == nil else {
                Task { await play(i) }
                return
            }
            chosen = i
            var stats = ListeningRecords.current
            stats.record(heard: question.correct.tones, chose: c.tones)
            ListeningRecords.save(stats)
            if i == question.answer { Haptics.correct() } else { Haptics.wrong() }
        } label: {
            VStack(spacing: 6) {
                ZhuyinWordView(headword: c.text, zhuyin: c.zhuyin, size: 28, weight: .heavy, pinyin: c.pinyin, language: "zh-TW")
                if answered {
                    Text(ToneLabel.names(c.tones))
                        .scaledFont(size: 12, weight: .semibold)
                        .foregroundStyle(i == question.answer ? Theme.ok : Theme.muted)
                }
            }
            .frame(maxWidth: .infinity, minHeight: 90)
            .background(Theme.card, in: .rect(cornerRadius: 18, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).stroke(tint, lineWidth: answered ? 2 : 1))
        }
        .buttonStyle(PressableStyle())
    }

    private func play(_ choice: Int) async {
        if let data = await audio.clip(question, choice: choice) { player.play(data: data) }
    }
}

// MARK: - The session's summary

/// After the eight items: each element's average over the words said (this session's corners of the hexagon), and the
/// thing to fix that came up most — how to fix it, on the word where it came up, and why.
struct ReviewSpeakSummary: View {
    let results: [ReviewSpeakView.ItemResult]

    @State private var why = false

    /// Each element's mean over the items that have it.
    static func averages(_ results: [ReviewSpeakView.ItemResult]) -> [PronunciationSkill: Int] {
        var sums: [PronunciationSkill: [Int]] = [:]
        for r in results {
            for (skill, v) in r.elements { sums[skill, default: []].append(v) }
        }
        return sums.compactMapValues { v in
            v.isEmpty ? nil : Int((Double(v.reduce(0, +)) / Double(v.count)).rounded())
        }
    }

    /// The kind of first issue that came up most (ties: the one that came first), how many times, and the first item it
    /// came up on.
    static func mostCommon(_ results: [ReviewSpeakView.ItemResult]) -> (result: ReviewSpeakView.ItemResult, count: Int)? {
        var counts: [SpeakIssue.Kind: Int] = [:]
        var first: [SpeakIssue.Kind: Int] = [:]
        for (i, r) in results.enumerated() {
            guard let kind = r.issue?.kind else { continue }
            counts[kind, default: 0] += 1
            if first[kind] == nil { first[kind] = i }
        }
        guard let top = counts.max(by: { a, b in
            a.value != b.value ? a.value < b.value : (first[a.key] ?? 0) > (first[b.key] ?? 0)
        }), let at = first[top.key] else { return nil }
        return (results[at], top.value)
    }

    var body: some View {
        let averages = Self.averages(results)
        let shown = PronunciationSkill.allCases.filter { averages[$0] != nil }
        VStack(alignment: .leading, spacing: 12) {
            if !shown.isEmpty {
                Text(L("今回の要素ごとの平均"))
                    .scaledFont(size: 15, weight: .bold)
                    .foregroundStyle(Theme.foreground)
                ForEach(shown) { skill in
                    row(skill, value: averages[skill] ?? 0)
                }
                if let weakest = shown.min(by: { (averages[$0] ?? 0) < (averages[$1] ?? 0) }),
                   (averages[weakest] ?? 100) < ProsodyScore.good {
                    Text(L("次に伸ばすなら「\(SkillText.name(weakest))」。\(SkillText.short(weakest))"))
                        .scaledFont(size: 12, weight: .semibold)
                        .foregroundStyle(Theme.primaryInk)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            if let common = Self.mostCommon(results), let issue = common.result.issue, let word = common.result.word {
                Divider()
                Text(L("いちばん多かった直す所"))
                    .scaledFont(size: 15, weight: .bold)
                    .foregroundStyle(Theme.foreground)
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(SpeakFeedbackText.topic(issue.kind))
                        .scaledFont(size: 17, weight: .heavy)
                        .foregroundStyle(Theme.destructive)
                    Text(L("\(common.count) 問"))
                        .scaledFont(size: 13, weight: .bold, monospacedDigit: true)
                        .foregroundStyle(Theme.muted)
                }
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: "lightbulb.fill")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(Theme.primaryInk)
                    Text(SpeakFeedbackText.fix(issue, word: word, breath: common.result.breath))
                        .scaledFont(size: 14, weight: .semibold)
                        .foregroundStyle(Theme.foreground)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Button {
                    withAnimation(.easeOut(duration: 0.2)) { why.toggle() }
                } label: {
                    Label(L("なぜ？"), systemImage: why ? "chevron.up" : "chevron.down")
                        .scaledFont(size: 12, weight: .bold)
                        .foregroundStyle(Theme.primaryInk)
                        .frame(minHeight: 36)
                }
                .buttonStyle(.plain)
                if why {
                    Text(SpeakFeedbackText.why(issue.kind))
                        .scaledFont(size: 12)
                        .foregroundStyle(Theme.foreground)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Theme.inset, in: .rect(cornerRadius: 10, style: .continuous))
                }
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.inset.opacity(0.5), in: .rect(cornerRadius: 16, style: .continuous))
        .accessibilityIdentifier("reviewSpeak.summary")
    }

    private func row(_ skill: PronunciationSkill, value: Int) -> some View {
        HStack(spacing: 10) {
            Text(SkillText.name(skill))
                .scaledFont(size: 13, weight: .semibold)
                .foregroundStyle(Theme.foreground)
                .frame(width: 96, alignment: .leading)
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(Theme.secondary)
                    Capsule().fill(ProsodyChartView.color(value))
                        .frame(width: max(8, geo.size.width * CGFloat(value) / 100))
                }
            }
            .frame(height: 8)
            Text(verbatim: "\(value)")
                .scaledFont(size: 13, weight: .bold, monospacedDigit: true)
                .foregroundStyle(Theme.foreground)
                .frame(width: 32, alignment: .trailing)
        }
        .accessibilityElement(children: .combine)
    }
}
