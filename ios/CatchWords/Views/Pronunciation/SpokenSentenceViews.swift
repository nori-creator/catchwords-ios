import SwiftUI

/// The score of a sentence said in the learning mode (owner 2026-12-09: 「毎回のアウトプットで、ユーザーの発音をスコアを
/// 出したい。通じるか通じないか、またタップしたら詳しい発音の要素の分析でどこを改善すればいいとか」「スコアはネイティブの度合い」):
/// whether it was understood, the number (ネイティブ度 when the tones and sounds were measured, else 総合), what the phone
/// heard, and the first thing to fix. Tapping opens the full result (`SpokenSentenceSheet`). The pair of
/// `SpeakGateBadge`, which does the same for a word or a chunk.
struct SpokenSentenceBadge: View {
    let sentence: SpokenSentence
    var onDetails: (() -> Void)? = nil

    var body: some View {
        Button { onDetails?() } label: { content }
            .buttonStyle(PressableStyle(scale: 0.98))
            .disabled(onDetails == nil)
            .accessibilityIdentifier("spokenSentence.badge")
    }

    private var content: some View {
        let total = sentence.total
        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .center, spacing: 12) {
                Image(systemName: icon)
                    .font(.system(size: 20, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: 44, height: 44)
                    .background(tint, in: Circle())
                    .accessibilityHidden(true)
                Text(title)
                    .scaledFont(size: 18, weight: .heavy)
                    .foregroundStyle(Theme.foreground)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 8)
                VStack(alignment: .trailing, spacing: 0) {
                    Text(sentence.isNative ? L("ネイティブ度") : L("総合"))
                        .scaledFont(size: 11, weight: .semibold)
                        .foregroundStyle(Theme.muted)
                        .lineLimit(1)
                    HStack(alignment: .firstTextBaseline, spacing: 2) {
                        Text(verbatim: "\(total)")
                            .scaledFont(size: 30, weight: .heavy, monospacedDigit: true)
                            .foregroundStyle(ProsodyChartView.color(total))
                        Text(L("点"))
                            .scaledFont(size: 13, weight: .bold)
                            .foregroundStyle(Theme.muted)
                    }
                }
                .accessibilityElement(children: .combine)
                .accessibilityLabel(L("\(total)点"))
            }
            if let heard = sentence.heard, !heard.isEmpty {
                Text(L("聞き取った文: \(heard)"))
                    .scaledFont(size: 14)
                    .foregroundStyle(Theme.foreground)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("spokenSentence.heard")
            }
            if let fix = SentenceResultPage.fixes(.init(sentence, samples: []), sentence: sentence.text).first {
                Label {
                    Text(fix.title)
                        .scaledFont(size: 14, weight: .semibold)
                        .foregroundStyle(Theme.foreground)
                        .fixedSize(horizontal: false, vertical: true)
                } icon: {
                    Image(systemName: "lightbulb.fill")
                        .foregroundStyle(Theme.gold)
                }
                .accessibilityIdentifier("spokenSentence.fix")
            }
            if onDetails != nil {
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
        if sentence.free { return L("聞き取りました") }
        switch sentence.understood {
        case .yes: return L("伝わりました")
        case .almost: return L("ほぼ伝わりました")
        case .hard: return L("伝わりにくい所がありました")
        case nil: return L("発音の結果")
        }
    }

    private var icon: String {
        if sentence.free { return "text.bubble.fill" }
        switch sentence.understood {
        case .yes, .almost: return "checkmark"
        case .hard: return "questionmark"
        case nil: return "waveform"
        }
    }

    private var tint: Color {
        if sentence.free { return Theme.primary }
        switch sentence.understood {
        case .yes: return Theme.ok
        case .almost, .hard: return Theme.gold
        case nil: return Theme.primary
        }
    }
}

/// While a sentence's score is being made (a second or two after the answer).
struct SpokenScoringLine: View {
    var body: some View {
        HStack(spacing: 8) {
            ProgressView()
            Text(L("採点しています…"))
                .scaledFont(size: 13, weight: .semibold)
                .foregroundStyle(Theme.muted)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .background(Theme.card, in: Capsule())
        .accessibilityIdentifier("spokenSentence.scoring")
    }
}

extension SentenceReadingView.Reading {
    /// A sentence said in the learning mode, as the result page reads it.
    init(_ s: SpokenSentence, samples: [Float]) {
        self.init(prosody: s.prosody, understood: s.understood, heardText: s.heard, mine: s.mine,
                  pauses: SentenceReading.pauseParts(s.prosody), samples: samples, fixed: s.fixed, share: s.share,
                  words: s.words, accuracy: s.accuracy, free: s.free)
    }
}

/// The full result of a sentence said in the learning mode: the sentence result page (`SentenceResultPage`) on the
/// last try, with the model's voice and melody fetched when it opens.
struct SpokenSentenceSheet: View {
    let turn: SpokenTurn
    @Environment(\.dismiss) private var dismiss
    @State private var player = LabPlayer()
    @State private var audio: Data?
    @State private var modelLine: [Double?] = []
    @State private var modelProsody: SentenceProsody?

    var body: some View {
        if let s = turn.sentence {
            SentenceResultPage(sentence: SentenceReading.Sentence(text: s.text, translation: nil, headword: ""),
                               reading: .init(s, samples: turn.lastTake), modelLine: modelLine,
                               modelProsody: modelProsody, count: "", previous: nil, isLast: true, modelAudio: audio,
                               player: player, onClose: { dismiss() })
                .task(id: s.text) { await loadModel(s.text) }
                .onDisappear { player.stop() }
        }
    }

    /// The model's voice, and its melody for the chart (as the sentence practice does).
    private func loadModel(_ text: String) async {
        guard audio == nil, let data = await SoundService.shared.pronunciationAudio(for: text) else { return }
        audio = data
        let n = SentenceReading.syllables(text)
        let made = await Task.detached(priority: .utility) { () -> (line: [Double?], prosody: SentenceProsody?) in
            guard let samples = AudioSamples.decode(data) else { return ([], nil) }
            let frames = PitchTracker.frames(samples)
            let pitch = ProsodyAnalyzer.track(frames)
            guard let p = SentenceProsody.measure(frames: frames, pitch: pitch, syllables: n),
                  let range = SentenceReading.ownRange(pitch) else { return ([], nil) }
            return (SentenceReading.line(pitch: pitch, times: frames.map(\.time), start: p.start, end: p.end, range: range), p)
        }.value
        modelLine = made.line
        modelProsody = made.prosody
    }
}
