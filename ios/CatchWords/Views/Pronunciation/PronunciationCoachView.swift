import SwiftUI
import UIKit

/// 発音チェック (docs/pronunciation-coach.md). The learner says the word; the app measures pitch, length and loudness on
/// the phone and compares each syllable with the natives' range on the learner's own scale. One score, the three parts,
/// and the one thing to fix first.
struct PronunciationCoachView: View {
    let word: WordTones
    let zhuyin: String?
    let pinyin: String?
    let language: String?

    @Environment(\.dismiss) private var dismiss
    @Environment(\.appReduceMotion) private var reduceMotion
    @State private var recorder = VoiceRecorder()
    @State private var range: SpeakerRange?
    @State private var measuring = false
    @State private var reference: NativeReference?
    @State private var referenceState: ReferenceState = .loading
    @State private var result: CoachResult?
    @State private var analysing = false
    @State private var problem: Problem?
    @State private var history: [PronunciationHistory.Attempt] = []
    /// The learner's last try, kept in memory only for 「聞き比べ」 (never saved; gone when the screen closes).
    @State private var lastTake: [Float] = []
    /// ゴールデンボイス: the last try with its pitch and lengths moved onto the natives' band (only in memory).
    @State private var golden: [Float]?
    /// ビフォー・アフター: this word's first and best try kept on this phone.
    @State private var keeps: PronunciationKeeps.Pair?
    @State private var player = LabPlayer()
    /// 「この音節を練習」: the syllable the learner is working on, and its last scores (3 tries).
    @State private var focus: Int?
    @State private var focusScores: [Int] = []
    /// The learner's own choice to see (true) or hide (false) their line while speaking; nil: the app decides.
    @State private var liveChoice: Bool?

    enum ReferenceState { case loading, ready, failed }
    enum Problem: Equatable { case micDenied, noInput, unheard }

    struct CoachResult: Equatable {
        let take: [NormalizedSyllable]
        let score: ProsodyScore
        /// The pitch every 10 ms from the first voice, as levels (the chart's line).
        let trace: [Double?]
        /// 通じる度: what the phone's own recognition heard.
        var heard: PronunciationCatch.Heard = .unavailable
        /// The try as measured, to cut it into syllables for 聞き比べ.
        var raw: ProsodyTake? = nil
    }

    static let focusTries = 3

    init(word: WordTones, zhuyin: String?, pinyin: String?, language: String?) {
        self.word = word
        self.zhuyin = zhuyin
        self.pinyin = pinyin
        self.language = language
        _range = State(initialValue: LearnerVoiceRange.current)
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    wordCard
                    if range == nil || measuring {
                        VoiceRangeCard(recorder: recorder, hasRange: range != nil) { measured in
                            LearnerVoiceRange.save(measured)
                            withAnimation(.easeOut(duration: 0.25)) {
                                range = measured
                                measuring = false
                            }
                        } onCancel: {
                            measuring = false
                        }
                    } else {
                        chartCard
                        if let result { resultCard(result) }
                        if let problem { problemCard(problem) }
                        footer
                    }
                }
                .padding(16)
                .padding(.bottom, 24)
            }
        }
        .background(Theme.background.ignoresSafeArea())
        .safeAreaInset(edge: .bottom) {
            if range != nil, !measuring { micBar }
        }
        .task {
            history = PronunciationHistory.attempts(word.headword)
            keeps = PronunciationKeeps.pair(word.headword)
            await loadReference()
        }
        .onDisappear {
            recorder.cancel()
            player.stop()
            lastTake = []
            golden = nil
        }
    }

    // MARK: - Parts

    private var header: some View {
        HStack {
            Text(L("発音チェック"))
                .scaledFont(size: 17, weight: .bold)
                .foregroundStyle(Theme.foreground)
            Spacer()
            Button { dismiss() } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(Theme.foreground)
                    .frame(width: 44, height: 44)
                    .background(Theme.card, in: Circle())
                    .overlay(Circle().stroke(Theme.border, lineWidth: 1))
            }
            .buttonStyle(PressableStyle(scale: 0.9))
            .accessibilityLabel(L("閉じる"))
            .accessibilityIdentifier("pron.close")
        }
        .padding(.horizontal, 16)
        .padding(.top, 12)
        .padding(.bottom, 6)
    }

    private var wordCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .hanCenter, spacing: 10) {
                ZhuyinWordView(headword: word.headword, zhuyin: zhuyin, size: 36, weight: .heavy,
                               pinyin: pinyin, language: language)
                Spacer(minLength: 8)
                DetailSpeakButton(text: word.headword, style: .hero)
            }
            sourceLine
        }
        .coachCard()
    }

    @ViewBuilder
    private var sourceLine: some View {
        HStack(alignment: .top, spacing: 6) {
            switch referenceState {
            case .loading:
                ProgressView().controlSize(.mini)
                Text(L("手本の音を分析しています…"))
            case .failed:
                Image(systemName: "exclamationmark.triangle")
                Text(L("手本の音を読み込めませんでした。通信を確かめて、もう一度開いてください。"))
            case .ready:
                switch reference?.source ?? .aiVoice {
                case .natives(let speakers, let recordings, true):
                    Image(systemName: "person.2.wave.2")
                    Text(L("台湾の人 \(speakers) 人の録音（\(recordings) 回）から作った範囲と比べます"))
                case .natives(let speakers, _, false):
                    Image(systemName: "person.2.wave.2")
                    Text(L("同じ声調の単語を台湾の人 \(speakers) 人が読んだ録音から作った範囲と比べます"))
                case .aiVoice:
                    Image(systemName: "waveform")
                    Text(L("今はアプリの AI 音声（台湾の発音）を分析した仮の範囲と比べます。ネイティブの録音が集まると置き換わります。"))
                }
            }
        }
        .scaledFont(size: 12)
        .foregroundStyle(Theme.muted)
        .fixedSize(horizontal: false, vertical: true)
    }

    private var chartCard: some View {
        let recording = recorder.phase == .recording
        return VStack(alignment: .leading, spacing: 10) {
            ProsodyChartView(
                syllables: word.syllables,
                band: reference?.band,
                take: recording ? nil : result?.take,
                totals: recording ? nil : result?.score.syllables.map(\.total),
                trace: recording ? (liveHidden ? nil : ProsodyChartView.trace(recorder.live, range: range)) : result?.trace,
                recording: recording
            )
            if liveHidden || liveChoice == false || (liveChoice == true && Self.mastered(history)) {
                fadeLine
            }
            HStack(spacing: 14) {
                legend(color: Theme.primary.opacity(0.25), text: L("ネイティブの範囲"))
                legend(color: result == nil || recording ? Theme.primaryInk : Theme.ok, text: L("あなたの声"))
            }
            Text(L("横は本当の時間です。声が出た瞬間をそろえて、手本とあなたの長さを比べます。"))
                .scaledFont(size: 11)
                .foregroundStyle(Theme.muted)
                .fixedSize(horizontal: false, vertical: true)
            Text(L("1 はあなたの一番低い声、5 は一番高い声です。声の高さが違う人どうしも、同じ目盛りで比べます。"))
                .scaledFont(size: 11)
                .foregroundStyle(Theme.muted)
                .fixedSize(horizontal: false, vertical: true)
        }
        .coachCard()
    }

    /// 補助を少しずつ外す (design: feedback that fades as the learner improves helps it stick — Austermann Hula et al.
    /// 2008): after three tries in a row in the natives' range, the line is not drawn while speaking; the answer comes
    /// when they finish. The learner can turn it back on.
    static func mastered(_ history: [PronunciationHistory.Attempt]) -> Bool {
        let recent = history.suffix(3)
        return recent.count == 3 && recent.allSatisfy { $0.score >= ProsodyScore.good }
    }

    private var liveHidden: Bool { liveChoice.map { !$0 } ?? Self.mastered(history) }

    private var fadeLine: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: liveHidden ? "eye.slash" : "eye")
                .foregroundStyle(Theme.primaryInk)
            Text(liveHidden ? L("線を見ずに言ってみましょう。言い終わってから答え合わせをします") : L("話している間も線を出しています"))
                .scaledFont(size: 12, weight: .semibold)
                .foregroundStyle(Theme.foreground)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 4)
            Button(liveHidden ? L("線を見ながら言う") : L("線を隠す")) {
                withAnimation(.easeOut(duration: 0.2)) { liveChoice = liveHidden }
            }
            .scaledFont(size: 12, weight: .bold)
        }
        .padding(10)
        .background(Theme.inset, in: .rect(cornerRadius: 12, style: .continuous))
    }

    private func legend(color: Color, text: String) -> some View {
        HStack(spacing: 6) {
            RoundedRectangle(cornerRadius: 3).fill(color).frame(width: 16, height: 8)
            Text(text).scaledFont(size: 12, weight: .medium).foregroundStyle(Theme.muted)
        }
    }

    private func resultCard(_ result: CoachResult) -> some View {
        let score = result.score
        return VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text(verbatim: "\(score.total)")
                    .scaledFont(size: 46, weight: .heavy, monospacedDigit: true)
                    .foregroundStyle(ProsodyChartView.color(score.total))
                VStack(alignment: .leading, spacing: 2) {
                    Text(verdict(score.total))
                        .scaledFont(size: 16, weight: .bold)
                        .foregroundStyle(Theme.foreground)
                    if let previous = history.dropLast().last {
                        Text(L("前回 \(previous.score) 点"))
                            .scaledFont(size: 12)
                            .foregroundStyle(Theme.muted)
                    }
                }
                Spacer(minLength: 0)
            }
            understoodLine(result.heard)
            VStack(spacing: 8) {
                meter(L("高さ"), score.pitch)
                meter(L("長さ"), score.length)
                meter(L("強さ"), score.loudness)
            }
            if let focus { focusLine(focus) }
            syllableCards(score)
            adviceLine(score.advice)
            compareRow
            if history.count >= 2 { trend }
        }
        .coachCard()
    }

    /// 「聞き比べ」: the model, the learner's own try, and both one after the other.
    private var compareRow: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                compareButton(L("手本を聞く"), icon: "speaker.wave.2.fill", index: 0) {
                    if let model = await modelAudio() { player.play(data: model) }
                }
                compareButton(L("自分の声を聞く"), icon: "person.wave.2.fill", index: 1) {
                    if !lastTake.isEmpty { player.play(samples: lastTake) }
                }
            }
            HStack(spacing: 8) {
                compareButton(L("続けて聞き比べる"), icon: "arrow.left.arrow.right", index: nil) {
                    guard let model = await modelAudio(), !lastTake.isEmpty else { return }
                    player.play([model, AudioSamples.wav(lastTake)])
                }
                compareButton(L("ゆっくり聞く"), icon: "tortoise.fill", index: nil) {
                    if let model = await modelAudio() { player.play(data: model, rate: Self.slowRate) }
                }
            }
            if word.syllables.count > 1 {
                compareButton(L("音節ごとに聞き比べる"), icon: "square.split.2x1", index: nil) {
                    await playBySyllable()
                }
            }
            if let golden { goldenRow(golden) }
            if let keeps, keeps.improved { beforeAfterRow(keeps) }
            Text(L("自分の声は、最初の録音と一番よい録音だけこの端末に残します（送信しません）。"))
                .scaledFont(size: 11)
                .foregroundStyle(Theme.muted)
        }
    }

    /// ゴールデンボイス: "you, saying it right" — your own voice with the natives' melody and timing, then the model.
    private func goldenRow(_ golden: [Float]) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            compareButton(L("自分の声で正しい言い方を聞く"), icon: "wand.and.stars", index: nil) {
                player.play([AudioSamples.wav(golden)])
            }
            compareButton(L("自分 → 正しい自分 → 手本"), icon: "list.number", index: nil) {
                guard !lastTake.isEmpty else { return }
                var clips = [AudioSamples.wav(lastTake), AudioSamples.wav(golden)]
                if let model = await modelAudio() { clips.append(model) }
                player.play(clips, gap: 0.5)
            }
            Text(L("あなたの声のまま、高さと長さだけをネイティブの範囲に動かした音です（子音・母音はそのまま）。"))
                .scaledFont(size: 11)
                .foregroundStyle(Theme.muted)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(10)
        .background(Theme.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 12))
    }

    /// ビフォー・アフター: the first try and the best one so far, to hear how far the learner came.
    private func beforeAfterRow(_ pair: PronunciationKeeps.Pair) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(L("ビフォー・アフター"))
                .scaledFont(size: 13, weight: .bold)
                .foregroundStyle(Theme.foreground)
            HStack(spacing: 8) {
                compareButton(L("最初 \(pair.first?.score ?? 0)点"), icon: "1.circle", index: nil) {
                    player.play(url: PronunciationKeeps.audioURL(word.headword, .first))
                }
                compareButton(L("一番よい \(pair.best?.score ?? 0)点"), icon: "star.circle", index: nil) {
                    player.play(url: PronunciationKeeps.audioURL(word.headword, .best))
                }
            }
            compareButton(L("続けて聞く"), icon: "arrow.right", index: nil) {
                let clips = [PronunciationKeeps.Which.first, .best].compactMap {
                    try? Data(contentsOf: PronunciationKeeps.audioURL(word.headword, $0))
                }
                player.play(clips, gap: 0.6)
            }
            Button(role: .destructive) {
                player.stop()
                PronunciationKeeps.remove(word.headword)
                withAnimation { keeps = nil }
            } label: {
                Text(L("この語の録音を消す"))
                    .scaledFont(size: 12, weight: .semibold)
            }
            .frame(minHeight: 44)
        }
        .padding(10)
        .background(Theme.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 12))
    }

    private func compareButton(_ title: String, icon: String, index: Int?, action: @escaping () async -> Void) -> some View {
        let active = index != nil && player.playingIndex == index
        return Button {
            Task { await action() }
        } label: {
            Label(title, systemImage: icon)
                .scaledFont(size: 13, weight: .bold)
                .foregroundStyle(active ? .white : Theme.primaryInk)
                .frame(maxWidth: .infinity, minHeight: 44)
                .background(active ? Theme.primary : Theme.primary.opacity(0.12), in: Capsule())
        }
        .buttonStyle(PressableStyle())
    }

    /// The model to listen to: a native's recording of this word in 発音ラボ when there is one (developers), else the
    /// AI voice.
    private func modelAudio() async -> Data? {
        if let native = LabStore.shared.correctTakes().first(where: { $0.headword == word.headword }),
           let data = try? Data(contentsOf: LabStore.audioURL(native.id)) {
            return data
        }
        return await SoundService.shared.pronunciationAudio(for: word.headword)
    }

    private func verdict(_ total: Int) -> String {
        if total >= ProsodyScore.good { return L("ネイティブの範囲です") }
        if total >= ProsodyScore.close { return L("あと少しです") }
        return L("手本を聞いて、もう一度")
    }

    private func meter(_ title: String, _ value: Int) -> some View {
        HStack(spacing: 10) {
            Text(title)
                .scaledFont(size: 13, weight: .semibold)
                .foregroundStyle(Theme.foreground)
                .frame(width: 44, alignment: .leading)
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

    /// 案 B: one card per syllable — its score in the signal colour, the one thing to fix in it, the model's and your
    /// own sound of just that syllable, and 「この音節を練習」 (the word is still said whole: a syllable said alone changes
    /// its tone, 3 before 3 above all — the card follows that syllable's score over the next tries).
    private func syllableCards(_ score: ProsodyScore) -> some View {
        let sandhi = ToneSandhi.surface(word)
        return VStack(spacing: 8) {
            ForEach(Array(word.syllables.enumerated()), id: \.offset) { i, s in
                syllableCard(i, s, score: score, sandhi: sandhi[safe: i])
            }
        }
    }

    /// The tone on the card: the dictionary's, and when natives say it otherwise in this word (変調), the tone said.
    static func toneLabel(_ s: ToneSandhi.Syllable?, written: Int) -> String {
        guard let s, s.said != s.written else { return ToneLabel.name(written) }
        return L("\(ToneLabel.name(s.written)) → \(ToneLabel.name(s.said))で言う")
    }

    static func sandhiNote(_ change: ToneSandhi.Change) -> String {
        switch change {
        case .thirdBeforeThird: L("第3声の前の第3声は、第2声で言います")
        case .yi: L("「\(String(ToneSandhi.yi))」は次の字の声調で変わります（第4声の前は第2声、ほかは第4声）")
        case .bu: L("「\(String(ToneSandhi.bu))」は第4声の前で第2声になります")
        }
    }

    private func syllableCard(_ i: Int, _ s: WordTones.Syllable, score: ProsodyScore, sandhi: ToneSandhi.Syllable?) -> some View {
        let total = score.syllables[safe: i]?.total ?? 0
        let colour = ProsodyChartView.color(total)
        let advice = ProsodyScore.advice(forSyllable: i, in: score.syllables, nativeSeconds: reference?.band.wordDuration ?? 0)
        let focused = focus == i
        return VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .center, spacing: 10) {
                VStack(spacing: 0) {
                    Text(verbatim: s.char).scaledFont(size: 24, weight: .heavy).foregroundStyle(Theme.foreground)
                    Text(verbatim: s.pinyin).scaledFont(size: 12).foregroundStyle(Theme.muted)
                }
                .frame(minWidth: 48)
                VStack(alignment: .leading, spacing: 2) {
                    Text(Self.toneLabel(sandhi, written: s.tone))
                        .scaledFont(size: 12, weight: .semibold)
                        .foregroundStyle(sandhi?.change == nil ? Theme.muted : Theme.primaryInk)
                    if let change = sandhi?.change {
                        Text(Self.sandhiNote(change))
                            .scaledFont(size: 11)
                            .foregroundStyle(Theme.muted)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Text(advice == .great ? L("ネイティブの範囲です") : Self.adviceText(advice, word: word))
                        .scaledFont(size: 13, weight: .semibold)
                        .foregroundStyle(Theme.foreground)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 4)
                Text(verbatim: "\(total)")
                    .scaledFont(size: 22, weight: .heavy, monospacedDigit: true)
                    .foregroundStyle(colour)
            }
            HStack(spacing: 8) {
                smallButton(L("手本"), icon: "speaker.wave.2.fill") { await playSyllable(i, model: true) }
                smallButton(L("自分"), icon: "person.wave.2.fill") { await playSyllable(i, model: false) }
                if word.syllables.count > 1 {
                    smallButton(focused ? L("練習をやめる") : L("この音節を練習"), icon: focused ? "xmark" : "scope") {
                        withAnimation(.easeOut(duration: 0.2)) {
                            focus = focused ? nil : i
                            focusScores = []
                        }
                    }
                }
            }
        }
        .padding(12)
        .background(colour.opacity(0.08), in: .rect(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(focused ? Theme.primary : colour.opacity(0.35), lineWidth: focused ? 2 : 1))
    }

    private func smallButton(_ title: String, icon: String, action: @escaping () async -> Void) -> some View {
        Button {
            Task { await action() }
        } label: {
            Label(title, systemImage: icon)
                .scaledFont(size: 12, weight: .bold)
                .foregroundStyle(Theme.primaryInk)
                .padding(.horizontal, 10)
                .frame(minHeight: 36)
                .background(Theme.primary.opacity(0.1), in: Capsule())
        }
        .buttonStyle(PressableStyle())
    }

    /// While practising one syllable: its scores over the last tries.
    private func focusLine(_ i: Int) -> some View {
        let s = word.syllables[safe: i]
        let passed = focusScores.filter { $0 >= ProsodyScore.good }.count
        let list = focusScores.map { "\($0)" }.joined(separator: " → ")
        let count = focusScores.count
        return HStack(alignment: .top, spacing: 8) {
            Image(systemName: "scope").foregroundStyle(Theme.primaryInk)
            VStack(alignment: .leading, spacing: 4) {
                Text(L("「\(s?.char ?? "")」を練習中：単語ごと言って、この音節の点を見ます"))
                    .scaledFont(size: 13, weight: .semibold)
                    .foregroundStyle(Theme.foreground)
                    .fixedSize(horizontal: false, vertical: true)
                Text(focusScores.isEmpty ? L("あと \(Self.focusTries) 回") :
                        L("\(list)（\(count) 回中 \(passed) 回 範囲内）"))
                    .scaledFont(size: 12, weight: .medium, monospacedDigit: true)
                    .foregroundStyle(Theme.muted)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.inset, in: .rect(cornerRadius: 14, style: .continuous))
    }

    /// 通じる度: whether the phone's own recognition (on this phone, never sent) heard the word.
    @ViewBuilder
    private func understoodLine(_ heard: PronunciationCatch.Heard) -> some View {
        switch heard {
        case .word:
            Label(L("音声認識に「\(word.headword)」と伝わりました"), systemImage: "checkmark.bubble.fill")
                .scaledFont(size: 13, weight: .bold)
                .foregroundStyle(Theme.ok)
        case .other(let text):
            Label(L("音声認識には「\(text)」と聞こえました"), systemImage: "questionmark.bubble.fill")
                .scaledFont(size: 13, weight: .bold)
                .foregroundStyle(Theme.destructive)
        case .unavailable:
            EmptyView()
        }
    }

    private func adviceLine(_ advice: ProsodyScore.Advice) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: advice == .great ? "sparkles" : "lightbulb")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(Theme.primaryInk)
            Text(adviceText(advice))
                .scaledFont(size: 15, weight: .semibold)
                .foregroundStyle(Theme.foreground)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.inset, in: .rect(cornerRadius: 14, style: .continuous))
    }

    private func adviceText(_ advice: ProsodyScore.Advice) -> String { Self.adviceText(advice, word: word) }

    /// The one thing to fix, in words (the coach and 発音でキャッチ).
    static func adviceText(_ advice: ProsodyScore.Advice, word: WordTones) -> String {
        let s = advice.syllable.map { word.label($0) } ?? ""
        switch advice {
        case .great: return L("どの音節もネイティブの範囲に入っています。この調子！")
        case .higher: return L("「\(s)」を、もっと高い声で言いましょう")
        case .lower: return L("「\(s)」を、もっと低い声で言いましょう")
        case .riseMore: return L("「\(s)」は、最後までしっかり上げましょう")
        case .fallMore: return L("「\(s)」は、高い所から一気に下げましょう")
        case .keepLevel: return L("「\(s)」は、高さを変えずにまっすぐ伸ばしましょう")
        case .followMovement: return L("「\(s)」の高さの動きを、青い帯に合わせましょう")
        case .longer: return L("「\(s)」を、もう少し長く伸ばしましょう")
        case .shorter: return L("「\(s)」を、もう少し短く言いましょう")
        case .stronger: return L("「\(s)」を、もう少し強く言いましょう")
        case .softer: return L("「\(s)」を、軽く弱めに言いましょう")
        case .followStress: return L("「\(s)」の声の強さの山を、手本に合わせましょう")
        case .faster(let t): return L("全体をもう少し速く、ひと息で言いましょう（手本は約 \(Self.seconds(t)) 秒）")
        case .slower(let t): return L("全体をもう少しゆっくり言いましょう（手本は約 \(Self.seconds(t)) 秒）")
        }
    }

    static func seconds(_ t: Double) -> String { String(format: "%.1f", t) }

    /// The last tries' scores, oldest first.
    private var trend: some View {
        let recent = Array(history.suffix(8))
        return HStack(spacing: 6) {
            Image(systemName: "chart.line.uptrend.xyaxis")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Theme.muted)
            Text(recent.map { "\($0.score)" }.joined(separator: " → "))
                .scaledFont(size: 12, weight: .medium, monospacedDigit: true)
                .foregroundStyle(Theme.muted)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
        .accessibilityLabel(L("これまでの点数"))
    }

    private func problemCard(_ problem: Problem) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: problem == .micDenied ? "mic.slash" : "ear")
                    .foregroundStyle(Theme.destructive)
                Text(problemText(problem))
                    .scaledFont(size: 14, weight: .semibold)
                    .foregroundStyle(Theme.foreground)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if problem == .micDenied {
                Button(L("設定を開く")) {
                    if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
                }
                .scaledFont(size: 14, weight: .semibold)
            }
        }
        .coachCard()
    }

    private func problemText(_ problem: Problem) -> String {
        switch problem {
        case .micDenied: L("マイクの使用が許可されていません。設定でマイクをオンにすると、発音をチェックできます。")
        case .noInput: L("マイクを使えませんでした。ほかのアプリが使っていないか確かめてください。")
        case .unheard: L("うまく聞き取れませんでした。静かな所で、少し大きな声ではっきり言ってみてください。")
        }
    }

    private var footer: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label(L("声は端末の中だけで分析し、保存も送信もしません"), systemImage: "lock")
                .scaledFont(size: 12)
                .foregroundStyle(Theme.muted)
            Button {
                measuring = true
            } label: {
                Label(L("声の高さをはかり直す"), systemImage: "slider.vertical.3")
                    .scaledFont(size: 13, weight: .semibold)
            }
            .accessibilityIdentifier("pron.remeasure")
        }
        .padding(.horizontal, 4)
    }

    private var micBar: some View {
        let recording = recorder.phase == .recording
        return VStack(spacing: 8) {
            Button(action: toggle) {
                ZStack {
                    Circle()
                        .stroke(Theme.primary.opacity(0.25), lineWidth: 6)
                        .scaleEffect(recording && !reduceMotion ? 1 + 0.25 * recorder.meter : 1)
                        .animation(.easeOut(duration: 0.1), value: recorder.meter)
                    Circle().fill(recording ? Theme.destructive : Theme.primary)
                    if analysing {
                        ProgressView().tint(.white)
                    } else {
                        Image(systemName: recording ? "stop.fill" : "mic.fill")
                            .font(.system(size: 28, weight: .semibold))
                            .foregroundStyle(.white)
                    }
                }
                .frame(width: 76, height: 76)
                .shadow(color: Theme.primary.opacity(0.3), radius: 10, y: 4)
            }
            .buttonStyle(PressableStyle(scale: 0.92))
            .disabled(analysing || referenceState != .ready)
            .accessibilityLabel(recording ? L("止める") : L("話す"))
            .accessibilityIdentifier("pron.mic")
            Text(recording ? L("話し終わると自動で止まります") : analysing ? L("分析しています…") : L("タップして、単語を言ってみましょう"))
                .scaledFont(size: 13, weight: .medium)
                .foregroundStyle(Theme.muted)
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 10)
        .padding(.bottom, 8)
        .background(Theme.background.opacity(0.96))
    }

    // MARK: - Actions

    private func loadReference() async {
        referenceState = .loading
        if let found = await NativeReferenceLoader.load(word) {
            reference = found
            referenceState = .ready
        } else {
            referenceState = .failed
        }
    }

    private func toggle() {
        if recorder.phase == .recording {
            recorder.stop()
            return
        }
        Haptics.selection()
        problem = nil
        Task {
            guard await VoiceRecorder.requestPermission() else {
                problem = .micDenied
                return
            }
            do {
                try recorder.start { samples in analyse(samples) }
            } catch {
                problem = .noInput
            }
        }
    }

    private func analyse(_ samples: [Float]) {
        guard let range, let band = reference?.band else { return }
        lastTake = samples
        golden = nil
        analysing = true
        Task {
            let v = await SpeakJudge.judge(samples, word: word, range: range, band: band)
            analysing = false
            guard let score = v.score else {
                problem = .unheard
                Haptics.warning()
                return
            }
            PronunciationHistory.add(word, score: score, understood: v.understood)
            history = PronunciationHistory.attempts(word.headword)
            if let focus, let s = score.syllables[safe: focus] {
                focusScores = Array((focusScores + [s.total]).suffix(Self.focusTries))
            }
            withAnimation(.easeOut(duration: 0.3)) {
                result = CoachResult(take: v.take, score: score, trace: v.trace, heard: v.heard, raw: v.raw)
            }
            if score.total >= ProsodyScore.good { Haptics.success() } else { Haptics.selection() }
            let headword = word.headword, total = score.total
            keeps = await Task.detached(priority: .utility) {
                PronunciationKeeps.keep(samples, score: total, headword: headword)
            }.value
            if let raw = v.raw {
                let made = await Task.detached(priority: .userInitiated) {
                    GoldenVoice.make(samples, take: raw, band: band, range: range)
                }.value
                if lastTake == samples { golden = made }
            }
        }
    }

    // MARK: - Syllable by syllable

    static let slowRate = 0.6

    /// One syllable: the model's (a native's lab recording, else the AI voice) or the learner's last try.
    private func playSyllable(_ i: Int, model: Bool) async {
        if model {
            guard let clip = await ModelVoice.load(word) else { return }
            let parts = SyllableClips.slices(clip.samples, take: clip.take)
            if let part = parts[safe: i], !part.isEmpty { player.play(samples: part) }
        } else {
            guard let raw = result?.raw, !lastTake.isEmpty else { return }
            let parts = SyllableClips.slices(lastTake, take: raw)
            if let part = parts[safe: i], !part.isEmpty { player.play(samples: part) }
        }
    }

    /// 學 (model), 學 (you), 校 (model), 校 (you)…
    private func playBySyllable() async {
        guard let clip = await ModelVoice.load(word), let raw = result?.raw, !lastTake.isEmpty else { return }
        let model = SyllableClips.slices(clip.samples, take: clip.take)
        let mine = SyllableClips.slices(lastTake, take: raw)
        let clips = SyllableClips.interleave(model: model, mine: mine).map { AudioSamples.wav($0) }
        player.play(clips, gap: 0.25)
    }
}

// MARK: - Measuring the learner's range

/// The first step (and 「声の高さをはかり直す」): a glide from the lowest to the highest comfortable 「あー」.
struct VoiceRangeCard: View {
    let recorder: VoiceRecorder
    let hasRange: Bool
    let onMeasured: (SpeakerRange) -> Void
    let onCancel: () -> Void

    @State private var measured: SpeakerRange?
    @State private var failed = false
    @State private var micDenied = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(L("まず、あなたの声の高さをはかります"))
                .scaledFont(size: 17, weight: .bold)
                .foregroundStyle(Theme.foreground)
            Text(L("人によって声の高さは違います。あなたの一番低い声から一番高い声までを 1〜5 の目盛りにして、ネイティブと同じ物差しで比べます。"))
                .scaledFont(size: 13)
                .foregroundStyle(Theme.muted)
                .fixedSize(horizontal: false, vertical: true)
            Label(L("ボタンを押したら、一番低い声から一番高い声まで、なめらかに「あー」と上げてください（3 秒ほど）。"),
                  systemImage: "arrow.up.right")
                .scaledFont(size: 14, weight: .semibold)
                .foregroundStyle(Theme.foreground)
                .fixedSize(horizontal: false, vertical: true)

            liveGlide

            if let measured {
                Text(L("あなたの声：\(Int(measured.lowHz.rounded())) Hz 〜 \(Int(measured.highHz.rounded())) Hz"))
                    .scaledFont(size: 14, weight: .bold, monospacedDigit: true)
                    .foregroundStyle(Theme.primaryInk)
                Button {
                    onMeasured(measured)
                } label: {
                    Text(L("この範囲で始める"))
                        .scaledFont(size: 16, weight: .bold)
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity, minHeight: 50)
                        .background(Theme.primary, in: Capsule())
                }
                .buttonStyle(PressableStyle())
                .accessibilityIdentifier("pron.rangeOK")
            }
            if failed {
                Text(L("うまくはかれませんでした。もう少し大きな声で、低い声から高い声までしっかり上げてください。"))
                    .scaledFont(size: 13, weight: .semibold)
                    .foregroundStyle(Theme.destructive)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if micDenied {
                Text(L("マイクの使用が許可されていません。設定でマイクをオンにすると、発音をチェックできます。"))
                    .scaledFont(size: 13, weight: .semibold)
                    .foregroundStyle(Theme.destructive)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: 12) {
                Button(action: measure) {
                    Label(recorder.phase == .recording ? L("止める") : (measured == nil ? L("はかる") : L("もう一度はかる")),
                          systemImage: recorder.phase == .recording ? "stop.fill" : "mic.fill")
                        .scaledFont(size: 15, weight: .bold)
                        .foregroundStyle(measured == nil ? .white : Theme.primaryInk)
                        .frame(maxWidth: .infinity, minHeight: 48)
                        .background(measured == nil ? Theme.primary : Theme.primary.opacity(0.12), in: Capsule())
                }
                .buttonStyle(PressableStyle())
                .accessibilityIdentifier("pron.measure")
                if hasRange {
                    Button(L("やめる"), action: onCancel)
                        .scaledFont(size: 15, weight: .semibold)
                }
            }
            Label(L("声は端末の中だけで分析し、保存も送信もしません"), systemImage: "lock")
                .scaledFont(size: 12)
                .foregroundStyle(Theme.muted)
        }
        .coachCard()
    }

    /// The glide drawn as it is sung (semitones, scaled to what has been heard so far).
    private var liveGlide: some View {
        let values = recorder.live
        let voiced = values.compactMap { $0 }
        let lo = (voiced.min() ?? 0) - 1, hi = (voiced.max() ?? 1) + 1
        return Canvas { ctx, size in
            var segment: [CGPoint] = []
            let window = max(300, values.count)
            func flush() {
                if segment.count > 1 {
                    ctx.stroke(ProsodyChartView.smooth(segment), with: .color(Theme.primaryInk),
                               style: StrokeStyle(lineWidth: 3, lineCap: .round))
                }
                segment.removeAll()
            }
            for (i, v) in values.enumerated() {
                guard let v else { flush(); continue }
                let x = size.width * CGFloat(i) / CGFloat(window - 1)
                let y = size.height - size.height * CGFloat((v - lo) / max(hi - lo, 1))
                segment.append(CGPoint(x: x, y: y))
            }
            flush()
        }
        .frame(height: 70)
        .background(Theme.secondary.opacity(0.6), in: .rect(cornerRadius: 12, style: .continuous))
        .accessibilityHidden(true)
    }

    private func measure() {
        if recorder.phase == .recording {
            recorder.stop()
            return
        }
        failed = false
        micDenied = false
        Task {
            guard await VoiceRecorder.requestPermission() else {
                micDenied = true
                return
            }
            recorder.maxSeconds = 6
            recorder.silenceToStop = 0.6
            try? recorder.start { samples in
                Task {
                    let range = await Task.detached(priority: .userInitiated) {
                        SpeakerRange.fromGlide(ProsodyAnalyzer.track(PitchTracker.frames(samples)).compactMap { $0 })
                    }.value
                    recorder.maxSeconds = 6
                    recorder.silenceToStop = 0.7
                    withAnimation(.easeOut(duration: 0.2)) {
                        measured = range
                        failed = range == nil
                    }
                    if range != nil { Haptics.success() } else { Haptics.warning() }
                }
            }
        }
    }
}

// MARK: - Style

extension View {
    /// The coach's white cards (the same as the word page's).
    func coachCard() -> some View {
        padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.card, in: .rect(cornerRadius: 24, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 24, style: .continuous).stroke(Theme.border, lineWidth: 1))
    }
}
