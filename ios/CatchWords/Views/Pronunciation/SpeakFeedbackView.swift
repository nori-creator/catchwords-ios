import SwiftUI

/// The result of one spoken try in 復習で発音 and the daily practice (2026-12-05, オーナー「復習問題でユーザーに発話させて、
/// それをチェックしたり、分析、スコア、データを出して…お手本と自分の発音の音声とグラフなどの視覚的なデータで比較」):
/// the score and whether the phone understood the word; this try's elements of the hexagon; up to three things to fix
/// (`SpeakDiagnosis`), each on its syllable with the learner's number against the natives', a small picture of the gap,
/// how to fix it and why (the research it rests on); the pitch chart on real time; and listening side by side — the
/// model, the learner, both, syllable by syllable, slowed down, and the learner's own voice said right (ゴールデンボイス).
struct SpeakFeedbackView: View {
    let verdict: SpeakVerdict
    let word: WordTones
    let band: ProsodyBand?
    var source: ReferenceSource? = nil
    /// The learner's try (16 kHz mono), only in memory.
    let samples: [Float]
    var golden: [Float]? = nil
    /// The score of the try before on this item (「前回 n 点」).
    var previous: Int? = nil
    let player: LabPlayer
    /// The first issue's 「なぜ？」 open from the start (the screenshots).
    var openWhyAtStart = false

    @State private var openWhy: Set<String> = []
    @State private var openElement: PronunciationSkill?
    /// The syllable the pass line heard in another tone (`SpeakGate.check`), read once when the result opens.
    @State private var slip: ToneSlip?
    /// The model in the learner's range (`ToneVariants.inRange`), made the first time it is asked for.
    @State private var ownRangeModel: [Float]?
    /// Moved into the learner's range, the model's tones were no longer clear to the judge (`checkedInRange`).
    @State private var ownRangeUnclear = false

    private var score: ProsodyScore? { verdict.score }
    private var diagnosis: SpeakDiagnosis? { verdict.diagnosis }
    private var surface: [ToneSandhi.Syllable] { ToneSandhi.surface(word) }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if let score {
                header(score)
                if let slip { ToneHeardCard(slip: slip, word: word, player: player) }
                elementsCard
                issuesCard
                if PronunciationExplain.enabled {
                    ExplainTryCard(word: word, verdict: verdict, issues: diagnosis?.issues ?? [], slip: slip)
                }
                syllableStrip(score)
                chartCard(score)
                compareCard
            }
        }
        .onAppear {
            if openWhyAtStart, let first = diagnosis?.issues.first ?? diagnosis?.polish { openWhy.insert(first.id) }
            if slip == nil { slip = SpeakGate.check(verdict, word: word).slip }
        }
    }

    // MARK: - Score

    private func header(_ score: ProsodyScore) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            // The tier sits under the verdict, not beside it: beside a 3-digit score it was squeezed into two lines
            // (「エクセレン／ト！」, CI preview 2026-12-05). One column, no fixedSize: a version with three fixedSize
            // never finished its first layout when the tier and 前回 shared a row (CI preview 2026-12-06, blank screen).
            HStack(alignment: .center, spacing: 12) {
                Text(verbatim: "\(score.total)")
                    .scaledFont(size: 46, weight: .heavy, monospacedDigit: true)
                    .foregroundStyle(ProsodyChartView.color(score.total))
                    .lineLimit(1)
                    .layoutPriority(1)
                    .accessibilityLabel(L("\(score.total)点"))
                VStack(alignment: .leading, spacing: 4) {
                    Text(Self.verdictLine(score.total))
                        .scaledFont(size: 16, weight: .bold)
                        .foregroundStyle(Theme.foreground)
                    if let tier = caughtTier {
                        Text(SpeakFeedbackText.tierName(tier))
                            .scaledFont(size: 12, weight: .heavy)
                            .foregroundStyle(.white)
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)
                            .padding(.horizontal, 9)
                            .padding(.vertical, 4)
                            .background(Theme.ok, in: Capsule())
                    }
                    if let previous {
                        Text(L("前回 \(previous) 点"))
                            .scaledFont(size: 12)
                            .foregroundStyle(Theme.muted)
                    }
                }
                Spacer(minLength: 0)
            }
            understood
        }
        .coachCard()
        .accessibilityIdentifier("speakFeedback.score")
    }

    private var caughtTier: PronunciationCatch.Tier? {
        if case .caught(let tier) = verdict.outcome { return tier }
        return nil
    }

    static func verdictLine(_ total: Int) -> String {
        if total >= ProsodyScore.good { return L("ネイティブの範囲です") }
        if total >= ProsodyScore.close { return L("あと少しです") }
        return L("手本を聞いて、もう一度")
    }

    /// 通じる度: whether the phone's own recognition (on this phone, never sent) heard the word.
    @ViewBuilder
    private var understood: some View {
        switch verdict.heard {
        case .word:
            Label(L("音声認識に「\(word.headword)」と伝わりました"), systemImage: "checkmark.bubble.fill")
                .scaledFont(size: 13, weight: .bold)
                .foregroundStyle(Theme.ok)
        case .other(let text) where takenBack:
            // The first text was another word, and one of the next candidates was the word (`SpeakGate.rescued`).
            Label(L("音声認識は最初「\(text)」と聞きましたが、候補に「\(word.headword)」がありました"),
                  systemImage: "checkmark.bubble.fill")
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

    // MARK: - Elements

    /// This try's corners of the hexagon (the word's own syllables only: a word without a stop has no 子音).
    private var elementsCard: some View {
        let values = diagnosis?.elements ?? [:]
        let shown = PronunciationSkill.allCases.filter { values[$0] != nil }
        return VStack(alignment: .leading, spacing: 10) {
            Text(L("要素ごとの点"))
                .scaledFont(size: 15, weight: .bold)
                .foregroundStyle(Theme.foreground)
            ForEach(shown) { skill in
                elementRow(skill, value: values[skill] ?? 0)
            }
            HStack(spacing: 10) {
                Text(SkillText.name(.vowel))
                    .scaledFont(size: 13, weight: .semibold)
                    .foregroundStyle(Theme.muted)
                    .frame(width: 96, alignment: .leading)
                Text(L("準備中"))
                    .scaledFont(size: 12, weight: .semibold)
                    .foregroundStyle(Theme.muted)
                Spacer()
            }
            .accessibilityElement(children: .combine)
        }
        .coachCard()
    }

    private func elementRow(_ skill: PronunciationSkill, value: Int) -> some View {
        let open = openElement == skill
        return VStack(alignment: .leading, spacing: 6) {
            Button {
                withAnimation(.easeOut(duration: 0.2)) { openElement = open ? nil : skill }
            } label: {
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
                    Image(systemName: open ? "chevron.up" : "info.circle")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Theme.muted)
                }
                .frame(minHeight: 32)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if open {
                Text(SkillText.meaning(skill))  // lang-ok: the app's own text (L), not the server's
                    .scaledFont(size: 12)
                    .foregroundStyle(Theme.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .accessibilityElement(children: .combine)
    }

    // MARK: - What to fix

    @ViewBuilder
    private var issuesCard: some View {
        let issues = diagnosis?.issues ?? []
        VStack(alignment: .leading, spacing: 12) {
            if !issues.isEmpty {
                Text(L("直す所"))
                    .scaledFont(size: 15, weight: .bold)
                    .foregroundStyle(Theme.foreground)
                ForEach(Array(issues.enumerated()), id: \.element.id) { n, issue in
                    issueCard(issue, number: n + 1, polish: false)
                }
            } else if let polish = diagnosis?.polish {
                Label(L("どの音節もネイティブの範囲です"), systemImage: "sparkles")
                    .scaledFont(size: 15, weight: .bold)
                    .foregroundStyle(Theme.ok)
                Text(L("さらに近づけるなら"))
                    .scaledFont(size: 13, weight: .bold)
                    .foregroundStyle(Theme.foreground)
                issueCard(polish, number: nil, polish: true)
            } else {
                Label(L("どの音節もネイティブの範囲に入っています。この調子！"), systemImage: "sparkles")
                    .scaledFont(size: 15, weight: .bold)
                    .foregroundStyle(Theme.ok)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .coachCard()
        .accessibilityIdentifier("speakFeedback.issues")
    }

    private func issueCard(_ issue: SpeakIssue, number: Int?, polish: Bool) -> some View {
        let tint = polish ? Theme.gold : Theme.destructive
        let breath = issue.syllable.flatMap { verdict.breaths[safe: $0] }
        let why = openWhy.contains(issue.id)
        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .center, spacing: 8) {
                if let number {
                    Text(verbatim: "\(number)")
                        .scaledFont(size: 13, weight: .heavy, monospacedDigit: true)
                        .foregroundStyle(.white)
                        .frame(width: 24, height: 24)
                        .background(tint, in: Circle())
                }
                if let k = issue.syllable, word.syllables.indices.contains(k) {
                    Text(verbatim: word.label(k))
                        .scaledFont(size: 15, weight: .heavy)
                        .foregroundStyle(Theme.foreground)
                    Text(SpeakText.toneLabel(surface[safe: k], written: word.syllables[k].tone))
                        .scaledFont(size: 11, weight: .semibold)
                        .foregroundStyle(Theme.muted)
                } else {
                    Text(L("言葉全体"))
                        .scaledFont(size: 15, weight: .heavy)
                        .foregroundStyle(Theme.foreground)
                }
                Spacer(minLength: 4)
                Text(SkillText.name(issue.skill))
                    .scaledFont(size: 11, weight: .bold)
                    .foregroundStyle(Theme.primaryInk)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Theme.primary.opacity(0.1), in: Capsule())
            }
            Text(SpeakFeedbackText.topic(issue.kind))
                .scaledFont(size: 16, weight: .bold)
                .foregroundStyle(tint)
            IssueGauge(issue: issue, breath: breath, tint: tint)
            Text(SpeakFeedbackText.measure(issue, breath: breath, syllables: word.syllables.count))
                .scaledFont(size: 12, weight: .semibold, monospacedDigit: true)
                .foregroundStyle(Theme.muted)
                .fixedSize(horizontal: false, vertical: true)
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: "lightbulb.fill")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(Theme.primaryInk)
                Text(SpeakFeedbackText.fix(issue, word: word, breath: breath))
                    .scaledFont(size: 14, weight: .semibold)
                    .foregroundStyle(Theme.foreground)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: 8) {
                smallButton(L("手本"), icon: "speaker.wave.2.fill") { await playPart(issue.syllable, model: true) }
                smallButton(L("自分"), icon: "person.wave.2.fill") { await playPart(issue.syllable, model: false) }
                Spacer(minLength: 0)
                Button {
                    withAnimation(.easeOut(duration: 0.2)) {
                        if why { openWhy.remove(issue.id) } else { openWhy.insert(issue.id) }
                    }
                } label: {
                    Label(L("なぜ？"), systemImage: why ? "chevron.up" : "chevron.down")
                        .scaledFont(size: 12, weight: .bold)
                        .foregroundStyle(Theme.primaryInk)
                        .frame(minHeight: 36)
                }
                .buttonStyle(.plain)
            }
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
        .padding(12)
        .background(tint.opacity(0.06), in: .rect(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(tint.opacity(0.3), lineWidth: 1))
    }

    // MARK: - Syllables

    /// One chip per syllable: its score in the signal colour; a tap plays the model's syllable, then the learner's.
    private func syllableStrip(_ score: ProsodyScore) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(L("音節ごとの点"))
                .scaledFont(size: 15, weight: .bold)
                .foregroundStyle(Theme.foreground)
            Text(L("押すと、手本 → 自分 の順にその音節だけ聞けます"))
                .scaledFont(size: 11)
                .foregroundStyle(Theme.muted)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(Array(word.syllables.enumerated()), id: \.offset) { i, s in
                        syllableChip(i, s, total: score.syllables[safe: i]?.total)
                    }
                }
            }
        }
        .coachCard()
    }

    private func syllableChip(_ i: Int, _ s: WordTones.Syllable, total: Int?) -> some View {
        let colour = ProsodyChartView.color(total)
        return Button {
            Task { await playPair(i) }
        } label: {
            VStack(spacing: 2) {
                Text(verbatim: s.char).scaledFont(size: 24, weight: .heavy).foregroundStyle(Theme.foreground)
                Text(verbatim: s.pinyin).scaledFont(size: 12).foregroundStyle(Theme.muted)
                Text(SpeakText.toneLabel(surface[safe: i], written: s.tone))
                    .scaledFont(size: 10, weight: .semibold)
                    .foregroundStyle(surface[safe: i]?.change == nil ? Theme.muted : Theme.primaryInk)
                    .lineLimit(2)
                    .multilineTextAlignment(.center)
                Text(verbatim: total.map { "\($0)" } ?? "–")
                    .scaledFont(size: 18, weight: .heavy, monospacedDigit: true)
                    .foregroundStyle(colour)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .frame(minWidth: 72)
            .background(colour.opacity(0.08), in: .rect(cornerRadius: 14, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(colour.opacity(0.35), lineWidth: 1))
        }
        .buttonStyle(PressableStyle())
        .accessibilityElement(children: .combine)
    }

    // MARK: - Chart

    private func chartCard(_ score: ProsodyScore) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            ProsodyChartView(syllables: word.syllables, band: band, take: verdict.take,
                             totals: score.syllables.map(\.total), trace: verdict.trace, height: 210)
            HStack(spacing: 14) {
                legend([Theme.primary.opacity(0.25)], text: L("ネイティブの範囲"))
                // The line takes each syllable's colour (green / gold / red), so the key shows all three.
                legend([ProsodyChartView.color(100), ProsodyChartView.color(ProsodyScore.close),
                        ProsodyChartView.color(0)], text: L("あなたの声"))
            }
            Text(L("横は本当の時間です。声が出た瞬間をそろえて、手本とあなたの長さを比べます。"))
                .scaledFont(size: 11)
                .foregroundStyle(Theme.muted)
                .fixedSize(horizontal: false, vertical: true)
            Text(L("1 はあなたの一番低い声、5 は一番高い声です。声の高さが違う人どうしも、同じ目盛りで比べます。"))
                .scaledFont(size: 11)
                .foregroundStyle(Theme.muted)
                .fixedSize(horizontal: false, vertical: true)
            if let source { sourceLine(source) }
        }
        .coachCard()
        .id("speakFeedback.chart")
    }

    private func legend(_ colors: [Color], text: String) -> some View {
        HStack(spacing: 6) {
            HStack(spacing: 0) {
                ForEach(colors.indices, id: \.self) { i in Rectangle().fill(colors[i]) }
            }
            .frame(width: colors.count > 1 ? 24 : 16, height: 8)
            .clipShape(RoundedRectangle(cornerRadius: 3))
            Text(text).scaledFont(size: 12, weight: .medium).foregroundStyle(Theme.muted)
        }
    }

    private func sourceLine(_ source: ReferenceSource) -> some View {
        HStack(alignment: .top, spacing: 6) {
            switch source {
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
        .scaledFont(size: 11)
        .foregroundStyle(Theme.muted)
        .fixedSize(horizontal: false, vertical: true)
    }

    // MARK: - Listening side by side

    private var compareCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(L("聞き比べる"))
                .scaledFont(size: 15, weight: .bold)
                .foregroundStyle(Theme.foreground)
            HStack(spacing: 8) {
                compareButton(L("手本を聞く"), icon: "speaker.wave.2.fill", index: 0) {
                    if let model = await Self.modelAudio(word) { player.play(data: model) }
                }
                compareButton(L("自分の声を聞く"), icon: "person.wave.2.fill", index: 1) {
                    if !samples.isEmpty { player.play(samples: samples) }
                }
            }
            HStack(spacing: 8) {
                compareButton(L("続けて聞き比べる"), icon: "arrow.left.arrow.right", index: nil) {
                    guard let model = await Self.modelAudio(word), !samples.isEmpty else { return }
                    player.play([model, AudioSamples.wav(samples)])
                }
                compareButton(L("ゆっくり聞く"), icon: "tortoise.fill", index: nil) {
                    if let model = await Self.modelAudio(word) { player.play(data: model, rate: SpeakText.slowRate) }
                }
            }
            if LearnerVoiceRange.current != nil {
                compareButton(L("手本をあなたの声の高さで聞く"), icon: "arrow.up.arrow.down", index: nil) {
                    if let made = await modelInYourRange() { player.play(samples: made) }
                }
                Text(ownRangeUnclear
                     ? L("この語は、高さを動かすと声調がはっきりしなくなるので、元の手本で聞いてください。")
                     : L("手本の声の高さだけを、あなたが話す声の高さに動かした音です。声色は手本のままです。"))
                    .scaledFont(size: 11)
                    .foregroundStyle(Theme.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if word.syllables.count > 1 {
                compareButton(L("音節ごとに聞き比べる"), icon: "square.split.2x1", index: nil) {
                    await playBySyllable()
                }
            }
            if let golden {
                VStack(alignment: .leading, spacing: 6) {
                    compareButton(L("自分の声で正しい言い方を聞く"), icon: "wand.and.stars", index: nil) {
                        player.play([AudioSamples.wav(golden)])
                    }
                    compareButton(L("自分 → 正しい自分 → 手本"), icon: "list.number", index: nil) {
                        guard !samples.isEmpty else { return }
                        var clips = [AudioSamples.wav(samples), AudioSamples.wav(golden)]
                        if let model = await Self.modelAudio(word) { clips.append(model) }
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
        }
        .coachCard()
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

    /// One syllable of the model or of the learner's try; the whole word for an issue of the whole word.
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

// MARK: - The picture of one gap

/// The learner's number against the natives', drawn: a 1–5 scale for a height, the two movements for a rise or a fall,
/// two bars for a length, the breath on its scale with the natives' zone, a sound heard as another.
struct IssueGauge: View {
    let issue: SpeakIssue
    var breath: ConsonantScore.Breath? = nil
    var tint: Color = Theme.destructive

    var body: some View {
        switch issue.unit {
        case .level:
            LevelTrack(mine: issue.mine, model: issue.model, tint: tint)
        case .movement:
            MovementSketch(mine: drawnSlope(issue.mine), model: drawnSlope(issue.model), tint: tint,
                           share: SpeakDiagnosis.movementShare(issue))
        case .share, .seconds:
            LengthBars(mine: issue.mine, model: issue.model, tint: tint)
        case .milliseconds:
            BreathZone(ms: issue.mine, aspirated: breath.map { $0.kind == .aspirated } ?? (issue.kind == .breathShort),
                       heard: breath?.vot != nil, tint: tint)
        case .chance:
            SoundHeard(wanted: issue.wanted ?? "", heard: issue.heard ?? "", mine: issue.mine, line: issue.model,
                       tint: tint)
        case .decibels:
            EmptyView()
        }
    }

    /// A fall is kept as a positive amount (`fallShort`); the sketch draws it going down.
    private func drawnSlope(_ v: Double) -> Double { issue.kind == .fallShort ? -v : v }
}

/// A height on the speaker's 1–5 scale: the model's (blue) and the learner's.
private struct LevelTrack: View {
    let mine: Double
    let model: Double
    let tint: Color

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width
            let xMine = Self.x(mine, width: w), xModel = Self.x(model, width: w)
            ZStack(alignment: .topLeading) {
                Capsule().fill(Theme.secondary).frame(width: w, height: 6).position(x: w / 2, y: 24)
                ForEach(1...5, id: \.self) { n in
                    Text(verbatim: "\(n)")
                        .scaledFont(size: 10, weight: .medium, monospacedDigit: true)
                        .foregroundStyle(Theme.muted)
                        .fixedSize()
                        .position(x: Self.x(Double(n), width: w), y: 42)
                }
                marker(L("手本"), color: Theme.primary).position(x: xModel, y: 8)
                Circle().fill(Theme.primary).frame(width: 12, height: 12).position(x: xModel, y: 24)
                ZStack {
                    Circle().fill(tint)
                    Circle().stroke(.white, lineWidth: 2)
                }
                .frame(width: 13, height: 13)
                .position(x: xMine, y: 24)
                marker(L("あなた"), color: tint).position(x: xMine, y: abs(xMine - xModel) < 44 ? 56 : 8)
            }
        }
        .frame(height: 64)
        .padding(.horizontal, 14)
        .accessibilityHidden(true)
    }

    static func x(_ v: Double, width: CGFloat) -> CGFloat { width * CGFloat((min(max(v, 1), 5) - 1) / 4) }

    private func marker(_ text: String, color: Color) -> some View {
        Text(text)
            .scaledFont(size: 10, weight: .bold)
            .foregroundStyle(color)
            .fixedSize()
    }
}

/// A rise or a fall over the syllable: the model's (dashed blue) and the learner's.
private struct MovementSketch: View {
    let mine: Double
    let model: Double
    let tint: Color
    let share: Double?

    var body: some View {
        HStack(alignment: .center, spacing: 14) {
            Canvas { ctx, size in
                let span = max(abs(mine), abs(model), 1)
                let mid = size.height / 2
                let scale = size.height * 0.42 / CGFloat(span)
                func path(_ slope: Double) -> Path {
                    var p = Path()
                    let rise = CGFloat(slope) * scale
                    p.move(to: CGPoint(x: 6, y: mid + rise / 2))
                    p.addCurve(to: CGPoint(x: size.width - 6, y: mid - rise / 2),
                               control1: CGPoint(x: size.width * 0.45, y: mid + rise / 2),
                               control2: CGPoint(x: size.width * 0.55, y: mid - rise / 2))
                    return p
                }
                var grid = Path()
                grid.move(to: CGPoint(x: 0, y: mid))
                grid.addLine(to: CGPoint(x: size.width, y: mid))
                ctx.stroke(grid, with: .color(Theme.border), lineWidth: 1)
                ctx.stroke(path(model), with: .color(Theme.primary), style: StrokeStyle(lineWidth: 3, lineCap: .round, dash: [6, 5]))
                ctx.stroke(path(mine), with: .color(tint), style: StrokeStyle(lineWidth: 4, lineCap: .round))
            }
            .frame(width: 120, height: 56)
            VStack(alignment: .leading, spacing: 4) {
                key(L("手本"), color: Theme.primary, dashed: true)
                key(L("あなた"), color: tint, dashed: false)
                if let share {
                    Text(L("手本の \(Int((share * 100).rounded()))%"))
                        .scaledFont(size: 12, weight: .heavy, monospacedDigit: true)
                        .foregroundStyle(tint)
                }
            }
            Spacer(minLength: 0)
        }
        .accessibilityHidden(true)
    }

    private func key(_ text: String, color: Color, dashed: Bool) -> some View {
        HStack(spacing: 6) {
            Capsule().fill(color.opacity(dashed ? 0.55 : 1)).frame(width: 18, height: dashed ? 3 : 4)
            Text(text).scaledFont(size: 11, weight: .semibold).foregroundStyle(Theme.muted)
        }
    }
}

/// Two lengths side by side: the model's and the learner's.
private struct LengthBars: View {
    let mine: Double
    let model: Double
    let tint: Color

    var body: some View {
        let top = max(mine, model, 1e-6)
        VStack(spacing: 6) {
            row(L("手本"), value: model, top: top, color: Theme.primary)
            row(L("あなた"), value: mine, top: top, color: tint)
        }
        .accessibilityHidden(true)
    }

    private func row(_ title: String, value: Double, top: Double, color: Color) -> some View {
        HStack(spacing: 8) {
            Text(title)
                .scaledFont(size: 11, weight: .semibold)
                .foregroundStyle(Theme.muted)
                .frame(width: 54, alignment: .leading)
            GeometryReader { geo in
                Capsule().fill(color)
                    .frame(width: max(6, geo.size.width * CGFloat(value / top)), height: 10)
                    .frame(maxHeight: .infinity, alignment: .center)
            }
            .frame(height: 14)
        }
    }
}

/// The breath from the burst to the voice on 0–120 ms, the natives' zone shaded: 50–90 ms for an aspirated stop,
/// under 30 ms for an unaspirated one.
private struct BreathZone: View {
    let ms: Double
    let aspirated: Bool
    let heard: Bool
    let tint: Color

    private static let top = 120.0

    static func x(_ v: Double, width: CGFloat) -> CGFloat { width * CGFloat(min(max(v, 0), top) / top) }

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width
            let lo = Self.x(aspirated ? 50 : 0, width: w), hi = Self.x(aspirated ? 90 : 30, width: w)
            ZStack(alignment: .topLeading) {
                Capsule().fill(Theme.secondary).frame(width: w, height: 10).position(x: w / 2, y: 22)
                Rectangle().fill(Theme.ok.opacity(0.35))
                    .frame(width: hi - lo, height: 10)
                    .position(x: (lo + hi) / 2, y: 22)
                Rectangle().fill(Theme.muted.opacity(0.6)).frame(width: 1.5, height: 18)
                    .position(x: Self.x(ConsonantMeasure.aspirationLine * 1000, width: w), y: 22)
                Text(L("目安"))
                    .scaledFont(size: 10, weight: .bold)
                    .foregroundStyle(Theme.ok)
                    .fixedSize()
                    .position(x: (lo + hi) / 2, y: 6)
                if heard || ms > 0 {
                    Image(systemName: "arrowtriangle.down.fill")
                        .font(.system(size: 12))
                        .foregroundStyle(tint)
                        .position(x: Self.x(ms, width: w), y: 9)
                }
                ForEach([0, 30, 60, 90, 120], id: \.self) { v in
                    Text(verbatim: "\(v)")
                        .scaledFont(size: 10, weight: .medium, monospacedDigit: true)
                        .foregroundStyle(Theme.muted)
                        .fixedSize()
                        .position(x: Self.x(Double(v), width: w), y: 40)
                }
            }
        }
        .frame(height: 48)
        .padding(.horizontal, 10)
        .accessibilityHidden(true)
    }
}

/// The sound the word wants and the one the AI ear heard, then how much the try sounded like the wanted one on
/// 0–100 %, the natives' range shaded from their line up (95 % of natives' right syllables are in it).
private struct SoundHeard: View {
    let wanted: String
    let heard: String
    let mine: Double
    let line: Double
    let tint: Color

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                pill(L("手本"), PhoneEar.display(wanted), color: Theme.primary)
                Image(systemName: "arrow.right")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(Theme.muted)
                pill(L("あなた"), PhoneEar.display(heard), color: tint)
                Spacer(minLength: 0)
            }
            GeometryReader { geo in
                let w = geo.size.width
                let lo = Self.x(line, width: w)
                ZStack(alignment: .topLeading) {
                    Capsule().fill(Theme.secondary).frame(width: w, height: 10).position(x: w / 2, y: 22)
                    Rectangle().fill(Theme.ok.opacity(0.35))
                        .frame(width: max(w - lo, 2), height: 10)
                        .position(x: (lo + w) / 2, y: 22)
                    Text(L("ネイティブの範囲"))
                        .scaledFont(size: 10, weight: .bold)
                        .foregroundStyle(Theme.ok)
                        .fixedSize()
                        .position(x: min(max((lo + w) / 2, 40), w - 40), y: 6)
                    Image(systemName: "arrowtriangle.down.fill")
                        .font(.system(size: 12))
                        .foregroundStyle(tint)
                        .position(x: Self.x(mine, width: w), y: 9)
                    ForEach([0, 50, 100], id: \.self) { v in
                        Text(verbatim: "\(v)%")
                            .scaledFont(size: 10, weight: .medium, monospacedDigit: true)
                            .foregroundStyle(Theme.muted)
                            .fixedSize()
                            .position(x: Self.x(Double(v) / 100, width: w), y: 40)
                    }
                }
            }
            .frame(height: 48)
            .padding(.horizontal, 10)
        }
        .accessibilityHidden(true)
    }

    static func x(_ v: Double, width: CGFloat) -> CGFloat { width * CGFloat(min(max(v, 0), 1)) }

    private func pill(_ title: String, _ sound: String, color: Color) -> some View {
        VStack(spacing: 2) {
            Text(title)
                .scaledFont(size: 10, weight: .semibold)
                .foregroundStyle(Theme.muted)
            Text(verbatim: sound)
                .scaledFont(size: 20, weight: .heavy)
                .foregroundStyle(color)
                .padding(.horizontal, 12)
                .padding(.vertical, 3)
                .background(color.opacity(0.12), in: Capsule())
        }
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
