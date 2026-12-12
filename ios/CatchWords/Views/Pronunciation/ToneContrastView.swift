import SwiftUI

/// 「言い分け」 (`ToneContrastDrill`, 2026-12-08): two words that differ only in tone side by side with their meanings;
/// the learner says the one marked, and a bar between the two shows which word a Taiwanese listener would take it for
/// (the tone judge's reading of the try against each word). Both words of a pair come one after the other, so the
/// difference is what is practised. The first try of each word goes into the records; a miss can be tried again after
/// the model.
///
/// On the daily practice page (`ToneContrastCard`).
struct ToneContrastView: View {
    /// For the app's previews, without sound or microphone: the item shown, and a try's share when given.
    var preview: Fixed? = nil

    struct Fixed {
        var items: [ToneContrastDrill.Item]
        var share: Double?
    }

    @Environment(\.dismiss) private var dismiss
    @State private var items: [ToneContrastDrill.Item] = []
    @State private var index = 0
    @State private var tries = 0
    @State private var last: ToneContrastDrill.Heard?
    @State private var firstRight = 0
    @State private var finished = false
    @State private var player = LabPlayer()
    @State private var audio: [String: Data] = [:]
    @State private var recorder = VoiceRecorder()
    @State private var range: SpeakerRange? = LearnerVoiceRange.current
    @State private var judging = false
    @State private var micProblem: String?
    @State private var recent = ToneContrastRecords.all

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if finished {
                        summary
                    } else if items.indices.contains(index) {
                        itemView(items[index])
                    } else {
                        ProgressView().frame(maxWidth: .infinity, minHeight: 120)
                    }
                }
                .padding(16)
            }
            .background(Theme.background.ignoresSafeArea())
            .navigationTitle(L("言い分け"))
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
            guard items.isEmpty else { return }
            if let preview {
                items = preview.items
                last = preview.share.map { ToneContrastDrill.Heard(share: $0) }
                tries = last == nil ? 0 : 1
            } else {
                begin()
            }
        }
    }

    // MARK: - One word

    private func itemView(_ item: ToneContrastDrill.Item) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Text(verbatim: "\(index + 1) / \(items.count)")
                    .scaledFont(size: 14, weight: .bold, monospacedDigit: true)
                    .foregroundStyle(Theme.muted)
                Spacer()
                Text(L("声調だけが違う2語"))
                    .scaledFont(size: 13, weight: .semibold)
                    .foregroundStyle(Theme.muted)
            }
            ProgressView(value: Double(index), total: Double(max(1, items.count)))
                .tint(Theme.primary)
            HStack(spacing: 12) {
                wordCard(item.pair.a, asked: item.saysA)
                wordCard(item.pair.b, asked: !item.saysA)
            }
            if let last {
                bar(item, last)
            }
            if range == nil, preview == nil {
                VoiceRangeCard(recorder: recorder, hasRange: false) { measured in
                    LearnerVoiceRange.save(measured)
                    range = measured
                } onCancel: {}
            } else {
                VStack(spacing: 10) {
                    HStack(spacing: 16) {
                        modelButton(item)
                        micButton(item)
                    }
                    if last == nil || judging || micProblem != nil { statusLine(item) }
                }
                .frame(maxWidth: .infinity)
            }
            if showsNext {
                Button(action: next) {
                    Text(index + 1 < items.count ? L("次へ") : L("結果を見る"))
                        .scaledFont(size: 15, weight: .bold)
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity, minHeight: 48)
                        .background(Theme.primary, in: Capsule())
                }
                .buttonStyle(PressableStyle())
                .accessibilityIdentifier("toneContrast.next")
            }
        }
        .task(id: item.id) { await loadAudio(item) }
    }

    /// One of the pair: the characters, the reading, the meaning; the one to say outlined in the app's blue.
    private func wordCard(_ word: ToneContrastDrill.Word, asked: Bool) -> some View {
        VStack(spacing: 6) {
            Text(asked ? L("これを言う") : " ")
                .scaledFont(size: 11, weight: .heavy)
                .foregroundStyle(.white)
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(asked ? Theme.primary : .clear, in: Capsule())
            ZhuyinWordView(headword: word.text, zhuyin: word.zhuyin, size: 34, weight: .heavy,
                           color: asked ? Theme.foreground : Theme.muted, pinyin: word.pinyin, language: "zh-TW")
            if let tones = word.tones {
                HStack(spacing: 6) {
                    ForEach(Array(ToneSandhi.surface(tones).enumerated()), id: \.offset) { _, s in
                        ToneGlyph(tone: s.said)
                            .stroke(asked ? Theme.primary : Theme.muted,
                                    style: StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round))
                            .frame(width: 26, height: 16)
                    }
                }
                .accessibilityHidden(true)
            }
            Text(Self.meaning(word.meaning))  // lang-ok: the app's own minimal-pair meanings (L), not server text
                .scaledFont(size: 13, weight: .semibold)
                .foregroundStyle(asked ? Theme.foreground : Theme.muted)
                .multilineTextAlignment(.center)
                .lineLimit(2)
                .minimumScaleFactor(0.8)
        }
        .frame(maxWidth: .infinity, minHeight: 150)
        .padding(.vertical, 8)
        .padding(.horizontal, 6)
        .background(Theme.card, in: .rect(cornerRadius: 18, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous)
            .stroke(asked ? Theme.primary : Theme.border, lineWidth: asked ? 2.5 : 1))
        .accessibilityElement(children: .combine)
    }

    /// Where the try landed between the two words: the marker's place is the asked word's share, the side of the
    /// asked word in its card's place (left for the first word), with the line in words under it.
    private func bar(_ item: ToneContrastDrill.Item, _ heard: ToneContrastDrill.Heard) -> some View {
        // the share of the left word (pair.a)
        let leftShare = item.saysA ? heard.share : 1 - heard.share
        let tint: Color = !heard.clear ? Theme.gold : heard.right ? Theme.ok : Theme.destructive
        let takenFor = heard.right ? item.word : item.other
        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: heard.right ? "checkmark.circle.fill" : "xmark.circle.fill")
                    .foregroundStyle(tint)
                    .accessibilityHidden(true)
                Text(line(item, heard, takenFor: takenFor))
                    .scaledFont(size: 15, weight: .bold)
                    .foregroundStyle(Theme.foreground)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("toneContrast.result")
            }
            GeometryReader { geo in
                let w = geo.size.width
                ZStack(alignment: .leading) {
                    Capsule().fill(Theme.secondary)
                    // the middle third: neither word clearly
                    Rectangle().fill(Theme.border.opacity(0.7))
                        .frame(width: w * (2 * ToneContrastDrill.clearShare - 1))
                        .offset(x: w * (1 - ToneContrastDrill.clearShare))
                    Circle()
                        .fill(tint)
                        .overlay(Circle().stroke(.white, lineWidth: 3))
                        .frame(width: 22, height: 22)
                        .offset(x: max(0, min(w - 22, w * (1 - leftShare) - 11)))
                }
            }
            .frame(height: 22)
            .accessibilityHidden(true)
            HStack {
                Text(verbatim: item.pair.a.text)
                Spacer()
                Text(verbatim: item.pair.b.text)
            }
            .scaledFont(size: 13, weight: .bold)
            .foregroundStyle(Theme.muted)
            .accessibilityHidden(true)
            if !(heard.right && heard.clear), let tones = item.word.tones,
               let k = ToneContrastDrill.differing(item.pair).first?.syllable {
                Text(ToneHeardCard.sayHint(ToneSandhi.surface(tones)[safe: k]?.said ?? 1))
                    .scaledFont(size: 14)
                    .foregroundStyle(Theme.foreground)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.secondary.opacity(0.6), in: .rect(cornerRadius: 14, style: .continuous))
    }

    private func line(_ item: ToneContrastDrill.Item, _ heard: ToneContrastDrill.Heard,
                      takenFor: ToneContrastDrill.Word) -> String {
        let meaning = Self.meaning(takenFor.meaning)
        // In the bar's middle third the judge is not sure either way (on careful Taiwanese syllables, most of its
        // misses fall here and few are clearly the other word — README 「言い分け」): say it leans, not that it was heard.
        if !heard.clear {
            return L("「\(takenFor.text)」寄りに聞こえました。もう少しはっきり言い分けましょう")
        }
        return L("「\(takenFor.text)」（\(meaning)）に聞こえました")
    }

    /// A pair word's meaning in the display language, from its id in `ToneContrastDrill.pairs`.
    static func meaning(_ key: String) -> String {
        switch key {
        case "buy": L("買う")
        case "sell": L("売る")
        case "soup": L("スープ")
        case "sugar": L("砂糖")
        case "scalding": L("（やけどするほど）熱い")
        case "mom": L("お母さん")
        case "scold": L("叱る")
        case "eight": L("数字の8")
        case "dad": L("お父さん")
        case "seven": L("数字の7")
        case "ride": L("（自転車・バイクに）乗る")
        case "chicken": L("ニワトリ")
        case "mail": L("郵送する")
        case "smoke": L("煙")
        case "eye": L("目")
        case "salt": L("塩")
        case "test": L("検査する")
        case "warm": L("温かい")
        case "ask": L("尋ねる")
        case "car": L("車")
        case "rideBike": L("自転車・バイクに乗る")
        case "classroom": L("教室")
        case "teacher": L("教師")
        case "owner": L("持ち主")
        case "chief": L("主任")
        case "sensei": L("先生")
        case "always": L("いつも")
        case "dumplings": L("水餃子")
        case "sleep": L("寝る")
        default: ""
        }
    }

    private func modelButton(_ item: ToneContrastDrill.Item) -> some View {
        Button {
            if let data = audio[item.word.text] { player.play(data: data) }
        } label: {
            Label(L("手本"), systemImage: "speaker.wave.2.fill")
                .scaledFont(size: 15, weight: .bold)
                .foregroundStyle(Theme.primaryInk)
                .padding(.horizontal, 20)
                .frame(minHeight: 48)
                .background(Theme.primary.opacity(0.12), in: Capsule())
        }
        .buttonStyle(PressableStyle())
        .disabled(preview == nil && audio[item.word.text] == nil)
        .accessibilityIdentifier("toneContrast.model")
    }

    private func micButton(_ item: ToneContrastDrill.Item) -> some View {
        Button {
            toggleMic(item)
        } label: {
            ZStack {
                Circle().fill(recorder.phase == .recording ? Theme.destructive : Theme.primary)
                if judging {
                    ProgressView().tint(.white)
                } else {
                    Image(systemName: recorder.phase == .recording ? "stop.fill" : "mic.fill")
                        .font(.system(size: 20, weight: .semibold))
                        .foregroundStyle(.white)
                }
            }
            .frame(width: 56, height: 56)
        }
        .buttonStyle(PressableStyle(scale: 0.92))
        .disabled(judging || preview != nil || last?.right == true || tries >= ToneContrastDrill.triesPerWord)
        .accessibilityLabel(recorder.phase == .recording ? L("止める") : L("話す"))
        .accessibilityIdentifier("toneContrast.mic")
    }

    private func statusLine(_ item: ToneContrastDrill.Item) -> some View {
        let text: String
        if let micProblem {
            text = micProblem
        } else if judging {
            text = L("聞き取っています…")
        } else if tries == 0 {
            text = L("青い枠の語を言ってみましょう。手本は、言った後に聞いても大丈夫です。")
        } else {
            text = L("手本を聞いて、もう一度")
        }
        return Text(text)
            .scaledFont(size: 14, weight: micProblem == nil ? .regular : .semibold)
            .foregroundStyle(micProblem == nil ? Theme.muted : Theme.destructive)
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity)
    }

    private var showsNext: Bool {
        guard !judging, recorder.phase != .recording else { return false }
        return last?.right == true || tries >= ToneContrastDrill.triesPerWord || (last != nil && preview != nil)
    }

    // MARK: - Summary

    private var summary: some View {
        let keys = Set(items.flatMap { ToneContrastDrill.contrasts($0.pair) })
        return VStack(alignment: .leading, spacing: 14) {
            Text(L("\(firstRight) / \(items.count) 語 1回目で言い分けられました"))
                .scaledFont(size: 26, weight: .heavy, monospacedDigit: true)
                .foregroundStyle(Theme.foreground)
                .fixedSize(horizontal: false, vertical: true)
            ForEach(keys.sorted(), id: \.self) { key in
                let tones = key.split(separator: "-").compactMap { Int($0) }
                let known = ToneContrastDrill.knows(recent[key] ?? [])
                HStack(spacing: 8) {
                    Image(systemName: known == true ? "checkmark.seal.fill" : known == false ? "arrow.triangle.2.circlepath" : "circle.dashed")
                        .foregroundStyle(known == true ? Theme.ok : Theme.muted)
                        .accessibilityHidden(true)
                    Text(verbatim: ToneLabel.names(tones))
                        .scaledFont(size: 14, weight: .bold)
                        .foregroundStyle(Theme.foreground)
                    Spacer(minLength: 0)
                    Text(known == true ? L("言い分けられています") : known == false ? L("まだ揺れがあります") : L("記録を集めています"))
                        .scaledFont(size: 13)
                        .foregroundStyle(Theme.muted)
                }
            }
            Button(action: begin) {
                Text(L("もう一度"))
                    .scaledFont(size: 16, weight: .bold)
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity, minHeight: 50)
                    .background(Theme.primary, in: Capsule())
            }
            .buttonStyle(PressableStyle())
            .accessibilityIdentifier("toneContrast.again")
        }
        .coachCard()
        .accessibilityIdentifier("toneContrast.summary")
    }

    // MARK: - Actions

    private func begin() {
        var rng = SystemRandomNumberGenerator()
        recent = ToneContrastRecords.all
        items = ToneContrastDrill.session(slipped: ToneContrastDrill.slipped(ToneTriageRecords.all), recent: recent,
                                          using: &rng)
        index = 0
        firstRight = 0
        finished = false
        clearTry()
    }

    private func clearTry() {
        recorder.cancel()
        tries = 0
        last = nil
        micProblem = nil
        judging = false
    }

    private func next() {
        player.stop()
        if index + 1 < items.count {
            clearTry()
            withAnimation(.easeOut(duration: 0.2)) { index += 1 }
        } else {
            clearTry()
            recent = ToneContrastRecords.all
            finished = true
        }
    }

    private func isCurrent(_ item: ToneContrastDrill.Item) -> Bool {
        items.indices.contains(index) && items[index].id == item.id
    }

    /// The model of both words (the AI voice), fetched when the pair comes up.
    private func loadAudio(_ item: ToneContrastDrill.Item) async {
        guard preview == nil else { return }
        for word in [item.pair.a, item.pair.b] where audio[word.text] == nil {
            if let data = await SoundService.shared.pronunciationAudio(for: word.text) { audio[word.text] = data }
        }
    }

    private func toggleMic(_ item: ToneContrastDrill.Item) {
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
                try recorder.start { samples in hear(samples, item) }
            } catch {
                micProblem = L("うまく聞き取れませんでした。静かな所で、少し大きな声ではっきり言ってみてください。")
            }
        }
    }

    /// Reads the try on the phone (nothing is kept or sent) against both words, on the syllables where they differ.
    private func hear(_ samples: [Float], _ item: ToneContrastDrill.Item) {
        guard let range, let judge = ToneJudge.shared, let asked = item.word.tones, let other = item.other.tones else {
            micProblem = L("うまく聞き取れませんでした。静かな所で、少し大きな声ではっきり言ってみてください。")
            return
        }
        let count = asked.syllables.count
        judging = true
        Task {
            let measured = await Task.detached(priority: .userInitiated) {
                ProsodyAnalyzer.analyzeWithTrace(samples, syllables: count)
            }.value
            judging = false
            if let measured { LearnerVoiceRange.heard(measured.take) }
            guard isCurrent(item) else { return }
            let take = measured.map { NormalizedSyllable.make($0.take, range: range) } ?? []
            let differing = ToneContrastDrill.differing(item.pair).map(\.syllable)
            guard take.count == count,
                  let heard = ToneContrastDrill.heard(asked: judge.judge(take, word: asked),
                                                      other: judge.judge(take, word: other), differing: differing) else {
                micProblem = L("うまく聞き取れませんでした。静かな所で、少し大きな声ではっきり言ってみてください。")
                Haptics.warning()
                return
            }
            record(item, heard)
        }
    }

    private func record(_ item: ToneContrastDrill.Item, _ heard: ToneContrastDrill.Heard) {
        tries += 1
        withAnimation(.easeOut(duration: 0.2)) { last = heard }
        if tries == 1 {
            if heard.right { firstRight += 1 }
            ToneContrastRecords.add(heard.right, pair: item.pair)
        }
        if heard.right {
            if heard.clear { Haptics.correct() } else { Haptics.selection() }
        } else {
            Haptics.wrong()
            guard tries < ToneContrastDrill.triesPerWord, let data = audio[item.word.text] else { return }
            let at = tries
            Task {
                try? await Task.sleep(for: .seconds(0.9))
                guard isCurrent(item), tries == at, recorder.phase != .recording, !judging else { return }
                player.play(data: data)
            }
        }
    }
}

/// On the daily practice page: 言い分け, with the contrast the learner slipped on lately when there is one.
struct ToneContrastCard: View {
    var onDone: () -> Void = {}

    /// The pair named on the card (買 / 賣).
    static var example: ToneContrastDrill.Pair { ToneContrastDrill.pairs[0] }

    @State private var open = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label(L("言い分け"), systemImage: "arrow.left.arrow.right")
                .scaledFont(size: 15, weight: .bold)
                .foregroundStyle(Theme.foreground)
            Text(L("\(Self.example.a.text)（\(ToneContrastView.meaning(Self.example.a.meaning))）と \(Self.example.b.text)（\(ToneContrastView.meaning(Self.example.b.meaning))）のように、声調だけが違う2語を続けて言い分けます。台湾の人にどちらに聞こえるかが、すぐ分かります（8語・約2分）。"))  // lang-ok: the app's own minimal-pair meanings (L), not server text
                .scaledFont(size: 13)
                .foregroundStyle(Theme.muted)
                .fixedSize(horizontal: false, vertical: true)
            Button {
                open = true
            } label: {
                Text(L("始める"))
                    .scaledFont(size: 15, weight: .bold)
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity, minHeight: 48)
                    .background(Theme.primary, in: Capsule())
            }
            .buttonStyle(PressableStyle())
            .accessibilityIdentifier("toneContrast.open")
        }
        .coachCard()
        .sheet(isPresented: $open, onDismiss: onDone) {
            ToneContrastView()
        }
    }
}
