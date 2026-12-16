import SwiftUI

/// Under one try's detailed result (`SpeakFeedbackView`): 「AI に説明してもらう」. The phone's numbers go to the server's text
/// AI (`PronunciationExplain`), the voice never does; the answer is the next thing to do and why, in the display language.
/// Developers only for now (`PronunciationExplain.enabled`).
struct ExplainTryCard: View {
    let word: WordTones
    let verdict: SpeakVerdict
    let issues: [SpeakIssue]
    let slip: ToneSlip?

    @State private var answer: PronunciationExplain.TryExplanation?
    @State private var asking = false
    @State private var failed = false

    /// `preset`: an answer already in hand (the UI previews).
    init(word: WordTones, verdict: SpeakVerdict, issues: [SpeakIssue], slip: ToneSlip?,
         preset: PronunciationExplain.TryExplanation? = nil) {
        self.word = word
        self.verdict = verdict
        self.issues = issues
        self.slip = slip
        _answer = State(initialValue: preset)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label(L("AI のことばで"), systemImage: "text.bubble")
                .scaledFont(size: 15, weight: .bold)
                .foregroundStyle(Theme.foreground)
            if let answer {
                Text(ReaderLanguage.shown(answer.advice))
                    .scaledFont(size: 16, weight: .semibold)
                    .foregroundStyle(Theme.foreground)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("explain.try.advice")
                if !ReaderLanguage.shown(answer.why).isEmpty {
                    Text(ReaderLanguage.shown(answer.why))
                        .scaledFont(size: 14)
                        .foregroundStyle(Theme.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
            } else {
                Button {
                    Task { await ask() }
                } label: {
                    HStack(spacing: 8) {
                        if asking { ProgressView().tint(Theme.primaryInk) }
                        Text(asking ? L("説明を書いています…") : L("AI に説明してもらう"))
                            .scaledFont(size: 15, weight: .bold)
                    }
                    .foregroundStyle(Theme.primaryInk)
                    .frame(maxWidth: .infinity, minHeight: 46)
                    .background(Theme.primary.opacity(0.12), in: Capsule())
                }
                .buttonStyle(PressableStyle())
                .disabled(asking)
                .accessibilityIdentifier("explain.try.ask")
                if failed {
                    Text(L("説明を作れませんでした。少ししてからもう一度押してください。"))
                        .scaledFont(size: 12, weight: .semibold)
                        .foregroundStyle(Theme.destructive)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Text(L("送るのは、この語と、端末が測った数（声調・点数・直す所）だけです。声は送りません。"))
                .scaledFont(size: 11)
                .foregroundStyle(Theme.muted)
                .fixedSize(horizontal: false, vertical: true)
        }
        .coachCard()
    }

    private func ask() async {
        guard !asking, let score = verdict.score else { return }
        asking = true
        failed = false
        let judged = ToneJudge.shared?.judge(verdict.take, word: word) ?? []
        let cause = slip.flatMap {
            ToneTriage.guess($0, last: ToneTriageRecords.last($0), listening: ListeningRecords.current)?.cause
        }
        let facts = PronunciationExplain.tryFacts(word: word, score: score.total, understood: verdict.understood,
                                                  judged: judged, issues: issues, cause: cause)
        let got = await PronunciationExplain.explain(facts)
        asking = false
        if let got {
            withAnimation(.easeOut(duration: 0.25)) { answer = got }
        } else {
            failed = true
        }
    }
}

/// On the daily practice page: 「今週のまとめ」 — the week's numbers put into words by the server's text AI (what got
/// better, the one thing to work on, why, the plan) and one practice of this page. Made when asked, kept a week on the
/// phone (`PronunciationExplainRecords`). Developers only for now.
struct WeekCoachCard: View {
    let history: [String: [PronunciationHistory.Attempt]]

    @State private var kept: PronunciationExplainRecords.Kept?
    @State private var asking = false
    @State private var failed = false

    /// `preset`: a summary already in hand (the UI previews); otherwise the one kept on the phone this week.
    init(history: [String: [PronunciationHistory.Attempt]], preset: PronunciationExplainRecords.Kept? = nil) {
        self.history = history
        _kept = State(initialValue: preset ?? PronunciationExplainRecords.kept())
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label(L("今週のまとめ"), systemImage: "sparkles")
                .scaledFont(size: 15, weight: .bold)
                .foregroundStyle(Theme.foreground)
            if let kept {
                line(L("良くなった所"), kept.explanation.good, tint: Theme.ok)
                line(L("今いちばん直す所"), kept.explanation.focus, tint: Theme.destructive)
                if !ReaderLanguage.shown(kept.explanation.why).isEmpty { line(L("なぜ"), kept.explanation.why, tint: Theme.muted) }
                line(L("今週やる事"), kept.explanation.plan, tint: Theme.primaryInk)
                if let name = kept.explanation.practice.flatMap(Self.practiceName) {
                    Text(L("おすすめの練習: \(name)"))
                        .scaledFont(size: 13, weight: .bold)
                        .foregroundStyle(Theme.primaryInk)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(Theme.primary.opacity(0.1), in: Capsule())
                }
                Text(L("\(kept.at.formatted(date: .abbreviated, time: .omitted)) に作りました。1週間たつと新しく作れます。"))
                    .scaledFont(size: 11)
                    .foregroundStyle(Theme.muted)
            } else if facts.tries == 0 {
                Text(L("この1週間はまだ発音の記録がありません。語を言ってみると、ここに1週間のまとめを作れます。"))
                    .scaledFont(size: 13)
                    .foregroundStyle(Theme.muted)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                Text(L("この1週間の数（言った回数・要素ごとの点・よくある間違い）から、良くなった所と次にやる事を AI が書きます。"))
                    .scaledFont(size: 13)
                    .foregroundStyle(Theme.muted)
                    .fixedSize(horizontal: false, vertical: true)
                Button {
                    Task { await ask() }
                } label: {
                    HStack(spacing: 8) {
                        if asking { ProgressView().tint(.white) }
                        Text(asking ? L("まとめを書いています…") : L("今週のまとめを作る"))
                            .scaledFont(size: 15, weight: .bold)
                    }
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity, minHeight: 48)
                    .background(Theme.primary, in: Capsule())
                }
                .buttonStyle(PressableStyle())
                .disabled(asking)
                .accessibilityIdentifier("explain.week.ask")
                if failed {
                    Text(L("まとめを作れませんでした。少ししてからもう一度押してください。"))
                        .scaledFont(size: 12, weight: .semibold)
                        .foregroundStyle(Theme.destructive)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Text(L("送るのは1週間の回数と点の平均だけです。声と、どの語を言ったかは送りません。"))
                    .scaledFont(size: 11)
                    .foregroundStyle(Theme.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .coachCard()
        .accessibilityIdentifier("explain.week")
    }

    private var facts: PronunciationExplain.WeekFacts {
        PronunciationExplain.weekFacts(history: history, listening: ListeningRecords.current,
                                       sentences: SentenceReadingRecords.all, said: SentenceHistory.all)
    }

    private func line(_ title: String, _ text: String, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title)
                .scaledFont(size: 12, weight: .heavy)
                .foregroundStyle(tint)
            Text(ReaderLanguage.shown(text))
                .scaledFont(size: 15, weight: .semibold)
                .foregroundStyle(Theme.foreground)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func ask() async {
        guard !asking else { return }
        asking = true
        failed = false
        let now = facts
        let got = await PronunciationExplain.explain(now)
        asking = false
        if let got {
            PronunciationExplainRecords.keep(now, got)
            withAnimation(.easeOut(duration: 0.25)) { kept = PronunciationExplainRecords.kept() }
        } else {
            failed = true
        }
    }

    /// The practices of the daily page, by the names their cards show.
    static func practiceName(_ id: String) -> String? {
        switch id {
        case "tone_pair": L("聞き分けの練習")
        case "tone_rule": L("変調の練習")
        case "tone_say": L("声の動かし方の練習")
        case "contrast": L("言い分け")
        case "trace": L("指でなぞって言う")
        case "sentence": L("文を読む")
        case "memory": L("声調を覚えているか")
        case "checkup": L("発音の健康診断")
        default: nil
        }
    }
}
