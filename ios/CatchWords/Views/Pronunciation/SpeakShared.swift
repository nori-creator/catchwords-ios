import SwiftUI
import UIKit

/// Words and pieces every speaking screen shares (復習・予習で言う, 発音でキャッチ, 毎日の発音練習, the lab). They lived in the
/// word page's 発音チェック until it was taken out (owner 2026-12-06: 「発音の機能、予習、復習の問題で使えそうな機能以外
/// 消していいわ」 — the word page's check was not kept).
enum SpeakText {
    /// The tone on the card: the dictionary's, and when natives say it otherwise in this word (変調), the tone said.
    static func toneLabel(_ s: ToneSandhi.Syllable?, written: Int) -> String {
        guard let s, s.said != s.written else { return ToneLabel.name(written) }
        return L("\(ToneLabel.name(s.written)) → \(ToneLabel.name(s.said))で言う")
    }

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
        case .faster(let t): return L("全体をもう少し速く、ひと息で言いましょう（手本は約 \(seconds(t)) 秒）")
        case .slower(let t): return L("全体をもう少しゆっくり言いましょう（手本は約 \(seconds(t)) 秒）")
        }
    }

    static func seconds(_ t: Double) -> String { String(format: "%.1f", t) }

    /// The slow playback of the model (「ゆっくり聞く」), pitch unchanged.
    static let slowRate = 0.6
}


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
