import SwiftUI

/// The result of one spoken answer in 復習・予習 (owner 2026-12-06: 「基本的には合格ラインを超えたかどうか、また点数だけにして」
/// 「タップしたら詳しい点数とかどこがネイティブと違ってうまく発音できてないかタップしたら見れるように」「不正解の場合はどこが間違った
/// かって一言解説入れて…どんな風に発音すべきかアドバイスも書いて」): 合格 / もう一度 / 不正解 and the score; when not passed, one
/// line on what was wrong and one on how to say it. Tapping opens the full feedback (`SpeakFeedbackView`).
struct SpeakGateBadge: View {
    let check: SpeakGate.Check
    let step: SpeakGate.Step
    var onDetails: (() -> Void)? = nil

    var body: some View {
        Button { onDetails?() } label: { content }
            .buttonStyle(PressableStyle(scale: 0.98))
            .disabled(onDetails == nil)
            .accessibilityIdentifier("speakGate.badge")
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .center, spacing: 12) {
                Image(systemName: icon)
                    .font(.system(size: 22, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: 44, height: 44)
                    .background(tint, in: Circle())
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .scaledFont(size: 20, weight: .heavy)
                        .foregroundStyle(Theme.foreground)
                    if case .again(let left) = step, check.countsAsTry {
                        Text(L("あと \(left) 回"))
                            .scaledFont(size: 12, weight: .semibold)
                            .foregroundStyle(Theme.muted)
                    }
                }
                Spacer(minLength: 8)
                if let score = check.score {
                    HStack(alignment: .firstTextBaseline, spacing: 2) {
                        Text(verbatim: "\(score)")
                            .scaledFont(size: 30, weight: .heavy, monospacedDigit: true)
                            .foregroundStyle(ProsodyChartView.color(score))
                        Text(L("点"))
                            .scaledFont(size: 13, weight: .bold)
                            .foregroundStyle(Theme.muted)
                    }
                    .accessibilityElement(children: .combine)
                    .accessibilityLabel(L("\(score)点"))
                }
            }
            if let problem = check.problem {
                Text(problem)
                    .scaledFont(size: 15, weight: .bold)
                    .foregroundStyle(Theme.foreground)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("speakGate.problem")
            }
            if let advice = check.advice {
                Label {
                    Text(advice)
                        .scaledFont(size: 14)
                        .foregroundStyle(Theme.foreground)
                        .fixedSize(horizontal: false, vertical: true)
                } icon: {
                    Image(systemName: "lightbulb.fill")
                        .foregroundStyle(Theme.gold)
                }
                .accessibilityIdentifier("speakGate.advice")
            }
            if onDetails != nil, check.score != nil {
                HStack(spacing: 4) {
                    Text(L("詳しく見る"))
                        .scaledFont(size: 13, weight: .semibold)
                    Image(systemName: "chevron.right")
                        .font(.system(size: 11, weight: .bold))
                }
                .foregroundStyle(Theme.primaryInk)
                .frame(maxWidth: .infinity, alignment: .trailing)
            }
        }
        .multilineTextAlignment(.leading)
        .coachCard()
        .overlay(RoundedRectangle(cornerRadius: 24, style: .continuous).stroke(tint.opacity(0.5), lineWidth: 1.5))
    }

    private var title: String {
        switch step {
        case .next: L("合格")
        case .again: check.countsAsTry ? L("もう一度") : L("もう一度言ってください")
        case .wrong: L("不正解")
        }
    }

    private var icon: String {
        switch step {
        case .next: "checkmark"
        case .again: "arrow.counterclockwise"
        case .wrong: "xmark"
        }
    }

    private var tint: Color {
        switch step {
        case .next: Theme.ok
        case .again: Theme.gold
        case .wrong: Theme.destructive
        }
    }
}

/// よくある間違い: what the learner's tries most often had off in the last four weeks, whether it is getting rarer, and a
/// practice of their own words for each (`PronunciationWeakness`).
struct WeaknessCard: View {
    let report: PronunciationWeakness.Report
    let onPractice: (PronunciationWeakness.Mistake) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(L("よくある間違い"))
                .scaledFont(size: 20, weight: .heavy)
                .foregroundStyle(Theme.foreground)
            Text(L("復習や練習で言った時の記録から（直近 4 週間）。声は残していません。"))
                .scaledFont(size: 12)
                .foregroundStyle(Theme.muted)
                .fixedSize(horizontal: false, vertical: true)
            if let rate = report.passRate {
                Label(L("復習の合格率 \(Int((rate * 100).rounded()))%（直近 2 週間・\(report.gateTries) 回）"),
                      systemImage: "checkmark.seal.fill")
                    .scaledFont(size: 13, weight: .bold)
                    .foregroundStyle(rate >= 0.8 ? Theme.ok : Theme.foreground)
            }
            if report.mistakes.isEmpty {
                Text(report.tries == 0
                     ? L("まだ記録がありません。復習で声に出して答えると、ここに苦手がまとまります。")
                     : L("同じ間違いが3回以上の所はまだありません。"))
                    .scaledFont(size: 13, weight: .semibold)
                    .foregroundStyle(Theme.muted)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                ForEach(report.mistakes) { m in
                    row(m)
                    if m.id != report.mistakes.last?.id { Divider() }
                }
            }
        }
        .coachCard()
        .accessibilityIdentifier("weakness.card")
    }

    private func row(_ m: PronunciationWeakness.Mistake) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(Self.name(m))
                    .scaledFont(size: 15, weight: .bold)
                    .foregroundStyle(Theme.foreground)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 4)
                Text(L("\(m.count) 回"))
                    .scaledFont(size: 13, weight: .bold, monospacedDigit: true)
                    .foregroundStyle(Theme.muted)
            }
            if let trend = Self.trend(m.trend) {
                Text(trend.text)
                    .scaledFont(size: 12, weight: .semibold)
                    .foregroundStyle(trend.color)
            }
            Text(verbatim: m.words.prefix(4).joined(separator: "、")) // l10n-ignore — Chinese words, listed the Chinese way
                .scaledFont(size: 13)
                .foregroundStyle(Theme.muted)
                .lineLimit(1)
            Button { onPractice(m) } label: {
                Label(L("この苦手を練習"), systemImage: "mic.fill")
                    .scaledFont(size: 14, weight: .bold)
                    .foregroundStyle(Theme.primaryInk)
                    .padding(.horizontal, 14)
                    .frame(minHeight: 40)
                    .background(Theme.primary.opacity(0.12), in: Capsule())
            }
            .buttonStyle(PressableStyle())
            .accessibilityIdentifier("weakness.practice.\(m.id)")
        }
    }

    static func trend(_ t: PronunciationWeakness.Trend) -> (text: String, color: Color)? {
        switch t {
        case .fewer: (L("前の2週間より減っています"), Theme.ok)
        case .more: (L("前の2週間より増えています"), Theme.destructive)
        case .same: (L("前の2週間と同じくらいです"), Theme.muted)
        case .unknown: nil
        }
    }

    /// 「第2声: 上がりが足りない」「第2声が第3声に聞こえた」「「zh」: 子音が違う音に聞こえる」.
    static func name(_ m: PronunciationWeakness.Mistake) -> String {
        if m.kind == PronunciationHistory.Mark.heardTone {
            guard let tone = m.tone else { return L("別の声調に聞こえた") }
            if let heard = m.heard.flatMap(Int.init) {
                return L("\(ToneLabel.name(tone))が\(ToneLabel.name(heard))に聞こえた")
            }
            return L("\(ToneLabel.name(tone))が別の声調に聞こえた")
        }
        if m.kind == PronunciationHistory.Mark.heardOther { return L("別の言葉に聞こえた") }
        guard let kind = SpeakIssue.Kind(rawValue: m.kind) else { return m.kind }
        let topic = SpeakFeedbackText.topic(kind)
        if let sound = m.sound, !sound.isEmpty { return L("「\(PhoneEar.display(sound))」: \(topic)") }
        if let tone = m.tone { return L("\(ToneLabel.name(tone)): \(topic)") }
        return topic
    }
}
