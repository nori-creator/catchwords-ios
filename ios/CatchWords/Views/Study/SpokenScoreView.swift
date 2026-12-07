import SwiftUI

/// The pronunciation coach's score of a spoken turn, small enough for a drill (owner 2026-12-07: the learning mode uses
/// the coach built in the other session): the characters said, each in its score's colour (the coach's colours —
/// `ProsodyChartView.color`), the total, and the one thing to fix (`PronunciationCoachView.adviceText`). A white card, so
/// it reads the same on the learner's blue and on white. Tapping it opens the coach's chart (`SpokenScoreSheet`).
///
/// When the target could be scored but the learner's voice range is not measured yet, a line offers to measure it once
/// (`VoiceRangeSheet`); a turn without a score (a free answer, a long sentence, no voice) shows nothing.
struct SpokenScoreLine: View {
    let turn: SpokenTurn
    /// The model, for the chart's 「手本を聞く」.
    let model: String
    @State private var open = false
    @State private var measuring = false

    var body: some View {
        Group {
            if let v = turn.verdict, let score = v.score, let tones = turn.tones {
                Button {
                    SoundService.shared.pon(open: true)
                    Haptics.selection()
                    open = true
                } label: {
                    card(score: score, tones: tones)
                }
                .buttonStyle(PressableStyle(scale: 0.97))
                .accessibilityIdentifier("spoken.score")
                .sheet(isPresented: $open) {
                    SpokenScoreSheet(turn: turn, verdict: v, tones: tones, model: model)
                        .presentationDetents([.large])
                }
            } else if turn.needsRange {
                Button {
                    measuring = true
                } label: {
                    Label(L("声の高さを一度はかると、声調の点数が出ます"), systemImage: "waveform.path.ecg")
                        .scaledFont(size: 13, weight: .semibold)
                        .foregroundStyle(Theme.primaryInk)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 9)
                        .background(Theme.card, in: Capsule())
                }
                .buttonStyle(PressableStyle(scale: 0.97))
                .accessibilityIdentifier("spoken.range")
                .sheet(isPresented: $measuring) { VoiceRangeSheet() }
            }
        }
        .transition(.opacity.combined(with: .scale(scale: 0.96)))
    }

    private func card(score: ProsodyScore, tones: WordTones) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .center, spacing: 12) {
                HStack(spacing: 1) {
                    ForEach(Array(tones.syllables.enumerated()), id: \.offset) { i, s in
                        Text(verbatim: s.char)
                            .font(.system(size: 22, weight: .bold))
                            .foregroundStyle(ProsodyChartView.color(score.syllables[safe: i]?.total))
                    }
                }
                .lineLimit(1)
                .minimumScaleFactor(0.6)
                Spacer(minLength: 4)
                VStack(alignment: .trailing, spacing: 0) {
                    Text(verbatim: "\(score.total)")
                        .scaledFont(size: 24, weight: .heavy, monospacedDigit: true)
                        .foregroundStyle(ProsodyChartView.color(score.total))
                    Text(L("発音"))
                        .scaledFont(size: 10, weight: .bold)
                        .foregroundStyle(Theme.muted)
                }
                Image(systemName: "chevron.right")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(Theme.muted.opacity(0.7))
            }
            Text(PronunciationCoachView.adviceText(score.advice, word: tones))
                .scaledFont(size: 13, weight: .semibold)
                .foregroundStyle(Theme.foreground)
                .multilineTextAlignment(.leading)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .frame(maxWidth: 420, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(Theme.card))
        .shadow(color: .black.opacity(0.08), radius: 10, y: 3)
        .accessibilityElement(children: .combine)
    }
}

/// The coach's chart of the try: the native band and the learner's line, syllable by syllable, the one fix, and the
/// learner's own voice and the model to hear again.
struct SpokenScoreSheet: View {
    let turn: SpokenTurn
    let verdict: SpeakVerdict
    let tones: WordTones
    let model: String
    @Environment(\.dismiss) private var dismiss
    @State private var player = LabPlayer()

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if let score = verdict.score {
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Text(L("\(score.total)点"))
                                .scaledFont(size: 34, weight: .heavy, monospacedDigit: true)
                                .foregroundStyle(ProsodyChartView.color(score.total))
                            Spacer()
                        }
                        Text(PronunciationCoachView.adviceText(score.advice, word: tones))
                            .scaledFont(size: 15, weight: .semibold)
                            .foregroundStyle(Theme.foreground)
                            .fixedSize(horizontal: false, vertical: true)
                        ProsodyChartView(syllables: tones.syllables, band: turn.reference?.band, take: verdict.take,
                                         totals: score.syllables.map(\.total), trace: verdict.trace, height: 230)
                    }
                    HStack(spacing: 12) {
                        Button {
                            player.play(samples: turn.lastTake)
                        } label: {
                            Label(L("自分の声を聞く"), systemImage: "play.fill")
                                .scaledFont(size: 14, weight: .bold)
                                .foregroundStyle(Theme.primaryInk)
                                .frame(maxWidth: .infinity, minHeight: 46)
                                .background(Theme.primary.opacity(0.12), in: Capsule())
                        }
                        .buttonStyle(PressableStyle())
                        .disabled(turn.lastTake.isEmpty)
                        Button {
                            player.stop()
                            SoundService.shared.speak(model)
                        } label: {
                            Label(L("手本を聞く"), systemImage: "speaker.wave.2.fill")
                                .scaledFont(size: 14, weight: .bold)
                                .foregroundStyle(Theme.primaryInk)
                                .frame(maxWidth: .infinity, minHeight: 46)
                                .background(Theme.primary.opacity(0.12), in: Capsule())
                        }
                        .buttonStyle(PressableStyle())
                    }
                    source
                    Label(L("声は端末の中だけで分析し、保存も送信もしません"), systemImage: "lock")
                        .scaledFont(size: 12)
                        .foregroundStyle(Theme.muted)
                }
                .padding(16)
                .frame(maxWidth: 640)
                .frame(maxWidth: .infinity)
            }
            .background(Theme.background.ignoresSafeArea())
            .navigationTitle(L("発音"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button(L("閉じる")) { dismiss() }
                }
            }
        }
        .onDisappear { player.stop() }
    }

    /// What the try was compared with (the coach's own wording).
    @ViewBuilder
    private var source: some View {
        if let ref = turn.reference {
            HStack(alignment: .top, spacing: 6) {
                switch ref.source {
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
            .scaledFont(size: 12)
            .foregroundStyle(Theme.muted)
            .fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// The learner's voice range, measured once with the coach's own card (`VoiceRangeCard`) and kept for every score.
struct VoiceRangeSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var recorder = VoiceRecorder()

    var body: some View {
        NavigationStack {
            ScrollView {
                VoiceRangeCard(recorder: recorder, hasRange: LearnerVoiceRange.current != nil) { measured in
                    LearnerVoiceRange.save(measured)
                    Haptics.success()
                    dismiss()
                } onCancel: {
                    dismiss()
                }
                .padding(16)
                .frame(maxWidth: 640)
                .frame(maxWidth: .infinity)
            }
            .background(Theme.background.ignoresSafeArea())
            .navigationTitle(L("声の高さ"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button(L("閉じる")) { dismiss() }
                }
            }
        }
        .onDisappear { recorder.cancel() }
    }
}
