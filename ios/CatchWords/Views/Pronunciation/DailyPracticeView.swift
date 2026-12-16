import Charts
import SwiftUI

/// 段5「毎日の発音練習ページ」の試作 (developers only until integration): today's five words (the hard tone pairs first),
/// the colour table of tone pairs, each tone's average, and the daily average over two weeks (`DailyPractice`). Built only
/// from the scores kept on this phone.
struct DailyPracticeView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(DexStore.self) private var dex
    @State private var recorder = VoiceRecorder()
    @State private var range: SpeakerRange? = LearnerVoiceRange.current
    @State private var history = PronunciationHistory.everything()
    /// The words being practised now (today's five, or one pair's words), and where in them.
    @State private var practice: [ReviewSpeak.Item] = []
    @State private var step = 0
    /// The mistake being practised (「この苦手を練習」), shown over the practice.
    @State private var focus: String?
    /// 「聞いてから言う」: the words whose listening step is done (each word is heard as A/B before it is said).
    @State private var listened: Set<String> = []
    @AppStorage("pron.daily.listenFirst") private var listenFirst = true
    /// ビフォー・アフター: words whose best try beat the first, biggest gain first (read from this phone on appear).
    @State private var grown: [Grown] = []

    struct Grown: Identifiable {
        let headword: String
        let pair: PronunciationKeeps.Pair
        var id: String { headword }
        var gain: Int { (pair.best?.score ?? 0) - (pair.first?.score ?? 0) }
    }
    @State private var player = LabPlayer()
    /// Today's words for 「声調を覚えているか」 (`ToneMemory`), picked once when the page opens: answering changes the
    /// records the pick is made from, and the list must not move under the card.
    @State private var recall: [ReviewSpeak.Source] = []
    /// The two tones to train the ear on (`TonePairDrill.pairsToTrain`; empty: none), read when the page opens and
    /// after a practice.
    @State private var earPair: [Int] = []
    /// The rule (3声＋3声, 一, 不) to practise (`ToneRuleDrill.rulesToTrain`; nil: none), read the same way.
    @State private var sandhiRule: ToneRuleDrill.Rule?
    /// The pair of tones to practise saying (`ToneSayDrill.targetsToTrain`; nil: none), with the slip's word, read the
    /// same way.
    @State private var sayPick: ToneSayDrill.Pick?
    /// 発音の健康診断: due (never taken, or a month since the last), and the last result; read when the page opens and
    /// after the check closes.
    @State private var checkupDue = false
    @State private var lastCheckup: PronunciationCheckup.Result?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if range == nil {
                        VoiceRangeCard(recorder: recorder, hasRange: false) { measured in
                            LearnerVoiceRange.save(measured)
                            range = measured
                        } onCancel: {}
                    } else if let range, step < practice.count {
                        practiceStep(range: range)
                    } else {
                        overview
                    }
                }
                .padding(16)
            }
            .background(Theme.background.ignoresSafeArea())
            .navigationTitle(L("毎日の発音練習"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    if step < practice.count {
                        Button(L("やめる")) { stopPractice() }
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button(L("閉じる")) { dismiss() }
                }
            }
        }
        .task {
            loadGrown()
            loadRecall()
            loadEarPair()
            loadSandhiRule()
            loadSayPick()
            loadCheckup()
        }
        .onDisappear {
            recorder.cancel()
            player.stop()
        }
    }

    private func loadCheckup() {
        checkupDue = CheckupRecords.isDue()
        lastCheckup = CheckupRecords.latest
    }

    /// After the check, the practices it may have changed are read again too.
    private func checkupClosed() {
        loadCheckup()
        history = PronunciationHistory.everything()
        loadRecall()
        loadEarPair()
        loadSandhiRule()
        loadSayPick()
    }

    private func loadSandhiRule() {
        sandhiRule = ToneRuleDrill.rulesToTrain(findings: ToneTriageRecords.all, recent: ToneRuleRecords.all).first
    }

    /// The slips' words are rebuilt from the learner's words (the dex and the word books) to find each pair of tones.
    private func loadSayPick() {
        let findings = ToneTriageRecords.all
        let heads = Set(findings.map(\.slip.headword))
        var tones: [WordTones] = []
        var seen: Set<String> = []
        for s in dex.stickers + Array(dex.bookStickers.values) {
            guard let w = s.word, heads.contains(w.headword), seen.insert(w.headword).inserted,
                  let t = WordTones.make(headword: w.headword, zhuyin: w.readingZhuyin, pinyin: w.pinyin) else { continue }
            tones.append(t)
        }
        sayPick = ToneSayDrill.targetsToTrain(findings: findings, words: tones, recent: ToneSayRecords.all).first
    }

    private func loadEarPair() {
        let first = TonePairDrill.pairsToTrain(findings: ToneTriageRecords.all, stats: ListeningRecords.current).first
        earPair = first.map { [$0.0, $0.1] } ?? []
    }

    private func loadRecall() {
        let all = words
        let tones = all.compactMap { WordTones.make(headword: $0.headword, zhuyin: $0.zhuyin, pinyin: $0.pinyin) }
        let today = ToneMemory.today(words: tones, records: ToneMemoryRecords.all, findings: ToneTriageRecords.all,
                                     history: history)
        recall = today.compactMap { w in all.first { $0.headword == w.headword } }
    }

    private func loadGrown() {
        let heads = Array(Set(words.map(\.headword)))
        grown = heads.compactMap { h in
            PronunciationKeeps.pair(h).flatMap { $0.improved ? Grown(headword: h, pair: $0) : nil }
        }
        .sorted { $0.gain > $1.gain }
    }

    // MARK: Data

    private var words: [ReviewSpeak.Source] { ReviewSpeakView.sources(dex) }

    /// Each word's dictionary tones (for old attempts saved without them, and for picking words by pair).
    private var known: [String: [Int]] {
        var out: [String: [Int]] = [:]
        for s in dex.stickers {
            guard let w = s.word, let t = WordTones.make(headword: w.headword, zhuyin: w.readingZhuyin, pinyin: w.pinyin) else { continue }
            out[w.headword] = t.syllables.map(\.tone)
        }
        return out
    }

    // MARK: Overview

    private var overview: some View {
        let tonesByWord = known
        let all = words
        let byPair = Self.wordsByPair(all, tones: tonesByWord)
        let pairs = DailyPractice.pairs(history, known: tonesByWord)
        let tones = DailyPractice.toneStats(history)
        let own = DailyPractice.ownAverage(history)
        let hard = DailyPractice.hardPairs(pairs, own: own)
        let todays = DailyPractice.todaysWords(all, tones: tonesByWord, history: history, hard: hard)
        let said = SentenceHistory.all
        return VStack(alignment: .leading, spacing: 16) {
            if checkupDue { CheckupCard(due: true, latest: lastCheckup) { checkupClosed() } }
            SkillRadarCard(report: PronunciationSkills.report(history, sentences: said), history: history, sentences: said)
            if PronunciationExplain.enabled { WeekCoachCard(history: history) }
            WeaknessCard(report: PronunciationWeakness.report(history)) { mistake in practise(mistake, from: all) }
            if !recall.isEmpty { ToneRecallCard(words: recall) }
            if earPair.count == 2 { TonePairCard(pair: (earPair[0], earPair[1])) { loadEarPair() } }
            if let sandhiRule { ToneRuleCard(rule: sandhiRule) { loadSandhiRule() } }
            if let sayPick {
                ToneSayCard(target: sayPick.target, word: sayPick.word, syllable: sayPick.syllable) { loadSayPick() }
            }
            ToneCarryCard(words: all, history: history)
            ToneContrastCard()
            ToneTraceCard()
            SentenceReadingCard()
            understoodCard
            todayCard(todays, hard: hard)
            pairTable(pairs, words: byPair)
            toneCard(tones, own: own)
            growthCard
            if !grown.isEmpty { grownCard }
            if !checkupDue, lastCheckup != nil { CheckupCard(due: false, latest: lastCheckup) { checkupClosed() } }
        }
    }

    /// Two-syllable words by their tone pair, 「1-4」.
    static func wordsByPair(_ words: [ReviewSpeak.Source], tones: [String: [Int]]) -> [String: [ReviewSpeak.Source]] {
        var out: [String: [ReviewSpeak.Source]] = [:]
        for w in words {
            guard let t = tones[w.headword], t.count == 2 else { continue }
            out["\(t[0])-\(t[1])", default: []].append(w)
        }
        return out
    }

    /// 通じる度 (design: the headline score): how often the phone's own recognition heard the word, this week and last.
    private var understoodCard: some View {
        let week = DailyPractice.understood(history)
        let before = DailyPractice.understood(history, endingDaysAgo: 7)
        return VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text(L("通じる度"))
                    .scaledFont(size: 17, weight: .heavy)
                    .foregroundStyle(Theme.foreground)
                Spacer()
                Text(verbatim: week.map { "\($0.average)%" } ?? "–")
                    .scaledFont(size: 34, weight: .heavy, monospacedDigit: true)
                    .foregroundStyle(week.map { ProsodyChartView.color($0.average) } ?? Theme.muted)
            }
            Text(week.map { L("この 7 日間、\($0.count) 回のうち音声認識に伝わった割合") } ?? L("言うたびに、端末の音声認識に伝わったかを数えます。"))
                .scaledFont(size: 12)
                .foregroundStyle(Theme.muted)
                .fixedSize(horizontal: false, vertical: true)
            if let week, let before {
                let diff = week.average - before.average
                Text(diff >= 0 ? L("前の 7 日より \(diff) ポイント上がりました") : L("前の 7 日より \(-diff) ポイント下がりました"))
                    .scaledFont(size: 12, weight: .semibold)
                    .foregroundStyle(diff >= 0 ? Theme.ok : Theme.destructive)
            }
        }
        .coachCard()
    }

    private func todayCard(_ todays: [ReviewSpeak.Source], hard: [String]) -> some View {
        let streak = DailyPractice.streak(history)
        let done = DailyPractice.today(history)
        return VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                Text(L("今日の 5 語"))
                    .scaledFont(size: 20, weight: .heavy)
                    .foregroundStyle(Theme.foreground)
                Spacer()
                Label(L("\(streak) 日連続"), systemImage: "flame.fill")
                    .scaledFont(size: 13, weight: .bold)
                    .foregroundStyle(streak > 0 ? Theme.gold : Theme.muted)
            }
            Text(hard.isEmpty ? L("今日はまだ言っていない単語から選びました。") : L("苦手な声調の組み合わせ（\(Self.pairName(hard[0]))）の単語を先に出しています。"))
                .scaledFont(size: 13)
                .foregroundStyle(Theme.muted)
                .fixedSize(horizontal: false, vertical: true)
            if todays.isEmpty {
                Text(L("今日の分は全部言いました。色の表から、ほかの組み合わせも練習できます。"))
                    .scaledFont(size: 13, weight: .semibold)
                    .foregroundStyle(Theme.ok)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                FlowWords(words: todays.map(\.headword))
                Button {
                    start(todays)
                } label: {
                    Text(L("練習を始める"))
                        .scaledFont(size: 16, weight: .bold)
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity, minHeight: 50)
                        .background(Theme.primary, in: Capsule())
                }
                .buttonStyle(PressableStyle())
                .accessibilityIdentifier("daily.start")
                Toggle(isOn: $listenFirst) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(L("聞いてから言う"))
                            .scaledFont(size: 14, weight: .semibold)
                        Text(L("言う前に、正しい言い方と声調を1か所変えた言い方を聞き分けます。"))
                            .scaledFont(size: 11)
                            .foregroundStyle(Theme.muted)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            Text(L("今日 \(done) 回言いました"))
                .scaledFont(size: 12)
                .foregroundStyle(Theme.muted)
        }
        .coachCard()
    }

    /// First syllable's tone down, second's across; each cell the average of the learner's tries on such words.
    private func pairTable(_ pairs: [String: DailyPractice.Stat], words: [String: [ReviewSpeak.Source]]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(L("声調の組み合わせ"))
                .scaledFont(size: 17, weight: .heavy)
                .foregroundStyle(Theme.foreground)
            Text(L("縦が1つ目の音節、横が2つ目の音節の声調です。押すと、その組み合わせの単語を練習できます。"))
                .scaledFont(size: 12)
                .foregroundStyle(Theme.muted)
                .fixedSize(horizontal: false, vertical: true)
            Grid(horizontalSpacing: 6, verticalSpacing: 6) {
                GridRow {
                    Color.clear.frame(width: 34, height: 1)
                    ForEach(1...5, id: \.self) { second in
                        Text(verbatim: Self.toneShort(second))
                            .scaledFont(size: 11, weight: .bold)
                            .foregroundStyle(Theme.muted)
                            .frame(maxWidth: .infinity)
                    }
                }
                ForEach(1...4, id: \.self) { first in
                    GridRow {
                        Text(verbatim: Self.toneShort(first))
                            .scaledFont(size: 11, weight: .bold)
                            .foregroundStyle(Theme.muted)
                            .frame(width: 34)
                        ForEach(1...5, id: \.self) { second in
                            pairCell("\(first)-\(second)", stat: pairs["\(first)-\(second)"], words: words["\(first)-\(second)"] ?? [])
                        }
                    }
                }
            }
            HStack(spacing: 12) {
                legend(Theme.ok, L("85点以上"))
                legend(Theme.gold, L("70〜84点"))
                legend(Theme.destructive, L("70点未満"))
            }
            Text(L("色は 3 回以上言った組み合わせだけに付きます。"))
                .scaledFont(size: 11)
                .foregroundStyle(Theme.muted)
        }
        .coachCard()
    }

    private func pairCell(_ pair: String, stat: DailyPractice.Stat?, words candidates: [ReviewSpeak.Source]) -> some View {
        let colour = Self.colour(stat)
        let average = stat.map { "\($0.average)" } ?? "–"
        let name = Self.pairName(pair)
        return Button {
            start(Array(candidates.prefix(5)))
        } label: {
            VStack(spacing: 2) {
                Text(verbatim: average)
                    .scaledFont(size: 14, weight: .heavy, monospacedDigit: true)
                Text(verbatim: "\(candidates.count)")
                    .scaledFont(size: 9, weight: .semibold, monospacedDigit: true)
                    .opacity(0.7)
            }
            .foregroundStyle(colour == nil ? Theme.muted : .white)
            .frame(maxWidth: .infinity, minHeight: 46)
            .background(colour ?? Theme.secondary, in: .rect(cornerRadius: 10, style: .continuous))
        }
        .buttonStyle(PressableStyle(scale: 0.94))
        .disabled(candidates.isEmpty)
        .accessibilityLabel(L("\(name)、\(average)点、単語 \(candidates.count) 個"))
    }

    private func legend(_ colour: Color, _ text: String) -> some View {
        HStack(spacing: 4) {
            RoundedRectangle(cornerRadius: 3).fill(colour).frame(width: 12, height: 12)
            Text(text).scaledFont(size: 11).foregroundStyle(Theme.muted)
        }
    }

    private func toneCard(_ tones: [Int: DailyPractice.Stat], own: Int?) -> some View {
        let hardTone = DailyPractice.hardTone(tones, own: own)
        return VStack(alignment: .leading, spacing: 10) {
            Text(L("声調ごと"))
                .scaledFont(size: 17, weight: .heavy)
                .foregroundStyle(Theme.foreground)
            ForEach(1...5, id: \.self) { tone in
                let stat = tones[tone]
                HStack(spacing: 10) {
                    Text(ToneLabel.name(tone))
                        .scaledFont(size: 13, weight: .bold)
                        .foregroundStyle(Theme.foreground)
                        .frame(width: 64, alignment: .leading)
                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            Capsule().fill(Theme.secondary)
                            Capsule().fill(Self.colour(stat) ?? Theme.border)
                                .frame(width: geo.size.width * CGFloat(stat?.average ?? 0) / 100)
                        }
                    }
                    .frame(height: 10)
                    Text(verbatim: stat.map { "\($0.average)" } ?? "–")
                        .scaledFont(size: 13, weight: .bold, monospacedDigit: true)
                        .foregroundStyle(Theme.muted)
                        .frame(width: 34, alignment: .trailing)
                }
            }
            if let hardTone {
                Text(L("\(ToneLabel.name(hardTone))が一番苦手なようです。変調（第3声＋第3声・\(String(ToneSandhi.yi))・\(String(ToneSandhi.bu))）は、実際に言う声調で数えています。"))
                    .scaledFont(size: 12, weight: .semibold)
                    .foregroundStyle(Theme.destructive)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                Text(L("変調（第3声＋第3声・\(String(ToneSandhi.yi))・\(String(ToneSandhi.bu))）は、実際に言う声調で数えています。"))
                    .scaledFont(size: 11)
                    .foregroundStyle(Theme.muted)
            }
        }
        .coachCard()
    }

    /// The words that improved most: the first try and the best one, to hear the difference.
    private var grownCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(L("伸びた語"))
                .scaledFont(size: 17, weight: .heavy)
                .foregroundStyle(Theme.foreground)
            ForEach(Array(grown.prefix(3))) { item in
                HStack(spacing: 10) {
                    Text(item.headword)
                        .scaledFont(size: 20, weight: .bold)
                        .foregroundStyle(Theme.foreground)
                    Text(verbatim: "\(item.pair.first?.score ?? 0) → \(item.pair.best?.score ?? 0)")
                        .scaledFont(size: 14, weight: .semibold, monospacedDigit: true)
                        .foregroundStyle(Theme.ok)
                    Spacer()
                    Button {
                        let clips = [PronunciationKeeps.Which.first, .best].compactMap {
                            try? Data(contentsOf: PronunciationKeeps.audioURL(item.headword, $0))
                        }
                        player.play(clips, gap: 0.6)
                    } label: {
                        Label(L("聞き比べる"), systemImage: "play.circle.fill")
                            .scaledFont(size: 13, weight: .bold)
                            .foregroundStyle(Theme.primaryInk)
                    }
                }
            }
            Text(L("最初の録音と一番よい録音を続けて流します。"))
                .scaledFont(size: 11)
                .foregroundStyle(Theme.muted)
        }
        .coachCard()
    }

    private var growthCard: some View {
        let points = DailyPractice.growth(history)
        return VStack(alignment: .leading, spacing: 10) {
            Text(L("成長（2週間）"))
                .scaledFont(size: 17, weight: .heavy)
                .foregroundStyle(Theme.foreground)
            if points.allSatisfy({ $0.average == nil }) {
                Text(L("練習すると、1日の平均点がここに並びます。"))
                    .scaledFont(size: 13)
                    .foregroundStyle(Theme.muted)
            } else {
                Chart {
                    ForEach(points.filter { $0.average != nil }) { p in
                        LineMark(x: .value("day", p.day, unit: .day), y: .value("score", p.average ?? 0))
                            .interpolationMethod(.monotone)
                            .foregroundStyle(Theme.primary)
                        PointMark(x: .value("day", p.day, unit: .day), y: .value("score", p.average ?? 0))
                            .foregroundStyle(Theme.primary)
                    }
                }
                .chartYScale(domain: 0...100)
                .chartXAxis {
                    AxisMarks(values: .stride(by: .day, count: 3)) { _ in
                        AxisGridLine()
                        AxisValueLabel(format: .dateTime.month(.defaultDigits).day())
                    }
                }
                .frame(height: 160)
            }
        }
        .coachCard()
    }

    // MARK: Practice

    @ViewBuilder
    private func practiceStep(range: SpeakerRange) -> some View {
        let item = practice[step]
        HStack {
            Text(verbatim: "\(step + 1) / \(practice.count)")
                .scaledFont(size: 14, weight: .bold, monospacedDigit: true)
                .foregroundStyle(Theme.muted)
            Spacer()
        }
        ProgressView(value: Double(step), total: Double(max(1, practice.count)))
            .tint(Theme.primary)
        if let focus {
            Label(L("練習中: \(focus)"), systemImage: "target")
                .scaledFont(size: 13, weight: .bold)
                .foregroundStyle(Theme.primaryInk)
                .fixedSize(horizontal: false, vertical: true)
        }
        if listenFirst, !listened.contains(item.id), let source = item.source {
            OwnWordListenView(source: source) {
                withAnimation(.easeOut(duration: 0.25)) { _ = listened.insert(item.id) }
            }
            .id("listen-\(item.id)")
        } else {
            ReviewSpeakItem(item: item, recorder: recorder, range: range, showsWordFirst: true) { _ in
                history = PronunciationHistory.everything()
                withAnimation(.easeOut(duration: 0.25)) { step += 1 }
            }
            .id(item.id)
        }
    }

    /// 「この苦手を練習」: the learner's own words with that mistake first, then others with the same tone or sound.
    private func practise(_ mistake: PronunciationWeakness.Mistake, from all: [ReviewSpeak.Source]) {
        let tones = all.compactMap { WordTones.make(headword: $0.headword, zhuyin: $0.zhuyin, pinyin: $0.pinyin) }
        let heads = PronunciationWeakness.practiceWords(for: mistake, words: tones)
        let list = heads.compactMap { h in all.first { $0.headword == h } }
        guard !list.isEmpty else { return }
        start(list)
        focus = WeaknessCard.name(mistake)
    }

    private func start(_ list: [ReviewSpeak.Source]) {
        guard !list.isEmpty else { return }
        focus = nil
        practice = list.map { ReviewSpeak.Item(id: "daily-\($0.stickerId)", kind: .sayWord, source: $0, phrase: nil, listening: nil) }
        step = 0
        listened = []
    }

    private func stopPractice() {
        recorder.cancel()
        history = PronunciationHistory.everything()
        practice = []
        step = 0
        listened = []
        focus = nil
    }

    // MARK: Names and colours

    static func colour(_ stat: DailyPractice.Stat?) -> Color? {
        guard let stat, stat.count >= DailyPractice.minTries else { return nil }
        if stat.average >= 85 { return Theme.ok }
        if stat.average >= DailyPractice.hardLine { return Theme.gold }
        return Theme.destructive
    }

    static func toneShort(_ tone: Int) -> String {
        tone == 5 ? L("軽") : "\(tone)"
    }

    /// 「2声＋4声」.
    static func pairName(_ pair: String) -> String {
        let tones = pair.split(separator: "-").compactMap { Int($0) }
        return tones.map { ToneLabel.name($0) }.joined(separator: "＋")
    }
}

/// Today's words in a wrapping row.
private struct FlowWords: View {
    let words: [String]

    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 76), spacing: 8, alignment: .leading)], alignment: .leading, spacing: 8) {
            ForEach(words, id: \.self) { w in
                Text(verbatim: w)
                    .scaledFont(size: 17, weight: .bold)
                    .foregroundStyle(Theme.foreground)
                    .lineLimit(1)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(Theme.secondary, in: Capsule())
            }
        }
    }
}
