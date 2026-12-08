import SwiftUI

/// 段2「聞き分け」: twelve questions — hear a word, pick the reading it was among readings that differ only in tone.
/// Every other question is in a native's voice from 発音ラボ when there are any (`ListeningDrill.session`). After each
/// answer: the right reading, and 「聞き比べ」 — the right one and the one chosen, one after the other. The learner's
/// confusions stay on this phone and steer the next sessions toward the readings they miss.
struct ListeningDrillView: View {
    static let length = 12

    @Environment(\.dismiss) private var dismiss
    @State private var questions: [ListeningDrill.Question] = []
    @State private var index = 0
    @State private var chosen: Int?
    @State private var right = 0
    @State private var stats = ListeningRecords.current
    @State private var player = LabPlayer()
    @State private var audio = ListeningAudio()
    @State private var loading = false
    @State private var failed = false
    @State private var finished = false
    @State private var started = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if !started {
                        intro
                    } else if finished {
                        summary
                    } else if questions.indices.contains(index) {
                        question(questions[index])
                    }
                }
                .padding(16)
            }
            .background(Theme.background.ignoresSafeArea())
            .navigationTitle(L("聞き分け"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button(L("閉じる")) { dismiss() }
                }
            }
            .onDisappear { player.stop() }
        }
    }

    // MARK: - Intro

    private var intro: some View {
        VStack(alignment: .leading, spacing: 14) {
            Image(systemName: "ear.and.waveform")
                .font(.system(size: 34, weight: .semibold))
                .foregroundStyle(Theme.primaryInk)
            Text(L("声調だけが違う言葉を聞いて、どれかを当てます。いろいろな声で聞くほど、聞き分ける力がつきます。"))
                .scaledFont(size: 15, weight: .semibold)
                .foregroundStyle(Theme.foreground)
                .fixedSize(horizontal: false, vertical: true)
            if let worst = stats.worstPair {
                Text(L("前回までに、\(ToneLabel.name(worst.0))と\(ToneLabel.name(worst.1))を取り違えやすいようでした（\(worst.2)回）。多めに出します。"))
                    .scaledFont(size: 13)
                    .foregroundStyle(Theme.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Button(action: begin) {
                Text(L("始める"))
                    .scaledFont(size: 16, weight: .bold)
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity, minHeight: 50)
                    .background(Theme.primary, in: Capsule())
            }
            .buttonStyle(PressableStyle())
            .accessibilityIdentifier("listen.start")
        }
        .coachCard()
    }

    // MARK: - One question

    private func question(_ q: ListeningDrill.Question) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Text(verbatim: "\(index + 1) / \(questions.count)")
                    .scaledFont(size: 14, weight: .bold, monospacedDigit: true)
                    .foregroundStyle(Theme.muted)
                Spacer()
                Label(voiceName(q.voice), systemImage: q.voice == .ai ? "waveform" : "person.wave.2")
                    .scaledFont(size: 13, weight: .semibold)
                    .foregroundStyle(Theme.muted)
            }
            ProgressView(value: Double(index), total: Double(max(1, questions.count)))
                .tint(Theme.primary)
            VStack(spacing: 10) {
                Button { Task { await play(q) } } label: {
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
                .accessibilityIdentifier("listen.play")
                Text(chosen == nil ? L("聞こえたのはどれ？") : L("もう一度聞く"))
                    .scaledFont(size: 14, weight: .semibold)
                    .foregroundStyle(Theme.muted)
                if failed {
                    Text(L("音声を読み込めませんでした"))
                        .scaledFont(size: 13, weight: .semibold)
                        .foregroundStyle(Theme.destructive)
                }
            }
            .frame(maxWidth: .infinity)
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)], spacing: 12) {
                ForEach(Array(q.choices.enumerated()), id: \.offset) { i, c in
                    choiceButton(q, i, c)
                }
            }
            if let chosen {
                feedback(q, chosen)
            }
            if case .reference = q.voice {
                ReferenceVoiceCredit()
            }
        }
        .task(id: q.id) {
            await play(q)
            prefetch(after: q)
        }
    }

    private func choiceButton(_ q: ListeningDrill.Question, _ i: Int, _ c: ListeningDrill.Choice) -> some View {
        let answered = chosen != nil
        let isAnswer = i == q.answer
        let isChosen = i == chosen
        let tint: Color = !answered ? Theme.border : isAnswer ? Theme.ok : isChosen ? Theme.destructive : Theme.border
        return Button {
            answer(q, i)
        } label: {
            VStack(spacing: 6) {
                ZhuyinWordView(headword: c.text, zhuyin: c.zhuyin, size: 30, weight: .heavy, pinyin: c.pinyin,
                               language: "zh-TW")
                if answered {
                    Text(ToneLabel.names(c.tones))
                        .scaledFont(size: 12, weight: .semibold)
                        .foregroundStyle(isAnswer ? Theme.ok : Theme.muted)
                }
            }
            .frame(maxWidth: .infinity, minHeight: 96)
            .background(Theme.card, in: .rect(cornerRadius: 18, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).stroke(tint, lineWidth: answered && (isAnswer || isChosen) ? 3 : 1))
        }
        .buttonStyle(PressableStyle())
        .disabled(answered)
        .accessibilityIdentifier("listen.choice.\(i)")
    }

    private func feedback(_ q: ListeningDrill.Question, _ chosen: Int) -> some View {
        let ok = chosen == q.answer
        let c = q.correct
        return VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: ok ? "checkmark.circle.fill" : "xmark.circle.fill")
                    .foregroundStyle(ok ? Theme.ok : Theme.destructive)
                Text(ok ? L("正解！") : L("聞こえたのは「\(c.text) \(c.pinyin)」（\(ToneLabel.names(c.tones))）でした"))
                    .scaledFont(size: 15, weight: .bold)
                    .foregroundStyle(Theme.foreground)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if !ok {
                HStack(spacing: 10) {
                    compareButton(L("正解を聞く"), q, q.answer)
                    compareButton(L("選んだ方を聞く"), q, chosen)
                }
            }
            Button(action: next) {
                Text(index + 1 < questions.count ? L("次へ") : L("結果を見る"))
                    .scaledFont(size: 16, weight: .bold)
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity, minHeight: 50)
                    .background(Theme.primary, in: Capsule())
            }
            .buttonStyle(PressableStyle())
            .accessibilityIdentifier("listen.next")
        }
        .coachCard()
    }

    private func compareButton(_ title: String, _ q: ListeningDrill.Question, _ choice: Int) -> some View {
        Button {
            Task {
                if let data = await clip(q, choice: choice) { player.play(data: data) }
            }
        } label: {
            Label(title, systemImage: "play.fill")
                .scaledFont(size: 13, weight: .bold)
                .foregroundStyle(Theme.primaryInk)
                .frame(maxWidth: .infinity, minHeight: 44)
                .background(Theme.primary.opacity(0.12), in: Capsule())
        }
        .buttonStyle(PressableStyle())
    }

    // MARK: - Summary

    private var summary: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(L("\(right) / \(questions.count) 問正解"))
                .scaledFont(size: 28, weight: .heavy, monospacedDigit: true)
                .foregroundStyle(Theme.foreground)
            if let worst = stats.worstPair {
                Text(L("\(ToneLabel.name(worst.0))と\(ToneLabel.name(worst.1))を取り違えやすいようです（これまでに\(worst.2)回）。次は多めに出します。"))
                    .scaledFont(size: 14, weight: .semibold)
                    .foregroundStyle(Theme.foreground)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                Text(L("取り違えはありませんでした"))
                    .scaledFont(size: 14, weight: .semibold)
                    .foregroundStyle(Theme.ok)
            }
            Button(action: begin) {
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

    // MARK: - Actions

    private func begin() {
        var rng = SystemRandomNumberGenerator()
        questions = ListeningDrill.session(count: Self.length, natives: LabStore.shared.takes, stats: stats, using: &rng)
        index = 0
        chosen = nil
        right = 0
        finished = false
        started = true
    }

    private func answer(_ q: ListeningDrill.Question, _ i: Int) {
        guard chosen == nil else { return }
        chosen = i
        stats.record(heard: q.correct.tones, chose: q.choices[i].tones)
        ListeningRecords.save(stats)
        if i == q.answer {
            right += 1
            Haptics.correct()
        } else {
            Haptics.wrong()
        }
    }

    private func next() {
        player.stop()
        if index + 1 < questions.count {
            index += 1
            chosen = nil
        } else {
            finished = true
        }
    }

    private func play(_ q: ListeningDrill.Question) async {
        loading = true
        failed = false
        let data = await clip(q, choice: q.answer)
        loading = false
        guard let data else {
            failed = true
            return
        }
        player.play(data: data)
    }

    private func prefetch(after q: ListeningDrill.Question) {
        guard let i = questions.firstIndex(of: q), questions.indices.contains(i + 1) else { return }
        let upcoming = questions[i + 1]
        Task { _ = await clip(upcoming, choice: upcoming.answer) }
    }

    private func clip(_ q: ListeningDrill.Question, choice: Int) async -> Data? { await audio.clip(q, choice: choice) }

    private func voiceName(_ voice: ListeningDrill.Voice) -> String {
        switch voice {
        case .ai: L("AI 音声")
        case .native(_, let speaker): L("ネイティブ（\(speaker)）")
        case .reference(let speaker): speaker == "F" ? L("録音（女性）") : L("録音（男性）")
        }
    }
}

/// The audio of the readings of listening questions (聞き分け and the review's listening items), kept while the screen is
/// open so a replay does not ask the AI voice again.
@MainActor
final class ListeningAudio {
    private var clips: [String: Data] = [:]

    /// One reading of a question: the question's own voice for its answer; for another reading, the same native if
    /// they recorded it, else another native, else (AI-voice sets) the AI voice.
    func clip(_ q: ListeningDrill.Question, choice: Int) async -> Data? {
        let c = q.choices[choice]
        switch q.voice {
        case .ai:
            let key = "ai:\(c.text)"
            if let hit = clips[key] { return hit }
            let data = await SoundService.shared.pronunciationAudio(for: c.text)
            if let data { clips[key] = data }
            return data
        case .reference(let speaker):
            // The same voice for every reading of the set; the AI voice where a reading is not bundled.
            if let url = ReferenceVoices.url(c, speaker: speaker), let data = try? Data(contentsOf: url) { return data }
            let key = "ai:\(c.text)"
            if let hit = clips[key] { return hit }
            let data = await SoundService.shared.pronunciationAudio(for: c.text)
            if let data { clips[key] = data }
            return data
        case .native(let id, let speaker):
            let takeId: UUID?
            if choice == q.answer {
                takeId = id
            } else {
                let same = LabStore.shared.takes.filter { $0.headword == c.text && WrongTonePlan.surface($0.saidTones) == c.tones }
                takeId = (same.first { $0.speaker == speaker } ?? same.first)?.id
            }
            guard let takeId else { return nil }
            return try? Data(contentsOf: LabStore.audioURL(takeId))
        }
    }
}

/// The source of 全字庫's recordings, as the licence asks (政府資料開放授權條款－第1版: name the source where it is used).
struct ReferenceVoiceCredit: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(L("録音の出典"))
                .scaledFont(size: 11, weight: .semibold)
            Text(verbatim: "數位發展部，CNS11643中文標準交換碼全字庫網站，https://www.cns11643.gov.tw（政府資料開放授權條款－第1版）")  // l10n-ignore lang-ok: the source named as its licence asks
                .scaledFont(size: 11)
                .textSelection(.enabled)
        }
        .foregroundStyle(Theme.muted)
        .frame(maxWidth: .infinity, alignment: .leading)
        .fixedSize(horizontal: false, vertical: true)
    }
}
